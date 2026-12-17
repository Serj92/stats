//
//  reader.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public protocol Reader_p {
    var popup: Bool { get }
    var preview: Bool { get }
    var sleep: Bool { get }
    
    func setup()
    func read()
    func terminate()
    
    func start()
    func pause()
    func stop()
    
    func lock()
    func unlock()
    
    func initStoreValues(title: String)
    func setInterval(_ value: Int)
    func sleepMode(state: Bool)
}

public protocol ReaderInternal_p {
    associatedtype T
    
    var value: T? { get }
    func read()
}

public protocol HistoryValues {
    var historyValues: [String: Double] { get }
}

internal func readerName(_ type: AnyClass) -> String {
    String(NSStringFromClass(type).split(separator: ".").last ?? "unknown")
}

open class Reader<T: Codable>: NSObject, ReaderInternal_p {
    public var log: NextLog {
        NextLog.shared.copy(category: "\(String(describing: self))")
    }
    private let stateLock = NSLock()
    private var _value: T?
    public var value: T? {
        get { self.stateLock.lock(); defer { self.stateLock.unlock() }; return self._value }
        set { self.stateLock.lock(); self._value = newValue; self.stateLock.unlock() }
    }
    public var name: String {
        readerName(type(of: self))
    }
    
    public var interval: Double? = nil
    public var defaultInterval: Int = 1
    public var popup: Bool = false
    public var preview: Bool = false
    public var sleep: Bool = false
    
    public var alignToSecondBoundary: Bool = false
    public var alignOffset: TimeInterval = 0
    
    public var callbackHandler: (T?) -> Void
    
    private let module: ModuleType
    private var history: Bool
    // Reader identity is fixed for its lifetime; build the DB/key string once instead of
    // re-interpolating NSStringFromClass(...) on every tick in callback().
    private lazy var moduleKey: String = "\(self.module.stringValue)@\(self.name)"
    private var repeatTask: Repeater?
    private var locked: Bool = true
    private var initlizalized: Bool = false
    
    private var _active: Bool = false
    public var active: Bool {
        get { self.stateLock.lock(); defer { self.stateLock.unlock() }; return self._active }
        set { self.stateLock.lock(); self._active = newValue; self.stateLock.unlock() }
    }
    
    private var lastDBWrite: Date? = nil

    private let historyQueue = DispatchQueue(label: "eu.exelban.readerHistoryQueue")
    private var lastHistoryRead: (uptime: TimeInterval, date: Date)? = nil
    
    private var alignGeneration: UInt = 0
    private let alignQueue = DispatchQueue(label: "eu.exelban.readerAlignQueue")

    private let readLock = NSLock()
    private var reading: Bool = false
    
    public init(_ module: ModuleType, popup: Bool = false, preview: Bool = false, history: Bool = false, callback: @escaping (T?) -> Void = {_ in }) {
        self.popup = popup
        self.preview = preview
        self.module = module
        self.history = history
        self.callbackHandler = callback
        
        super.init()
        DB.shared.setup(T.self, self.moduleKey)
        if let lastValue = DB.shared.findOne(T.self, key: self.moduleKey) {
            self.value = lastValue
            callback(lastValue)
        }
        self.setup()
        
        debug("Successfully initialize reader", log: self.log)
    }
    
    deinit {
        DB.shared.insert(key: self.moduleKey, value: self.value)
    }
    
    public func initStoreValues(title: String) {
        guard self.interval == nil else { return }
        let updateInterval = Store.shared.int(key: "\(title)_updateInterval", defaultValue: self.defaultInterval)
        self.interval = Double(updateInterval)
    }
    
    public func callback(_ value: T?) {
        let moduleKey = self.moduleKey
        self.value = value
        if let value {
            self.recordHistory(value)
            self.callbackHandler(value)
            SystemStats.shared.send(key: moduleKey, value: value)
            if let ts = self.lastDBWrite, let interval = self.interval, Date().timeIntervalSince(ts) > interval * 10 {
                DB.shared.insert(key: moduleKey, value: value)
                self.lastDBWrite = Date()
            } else if self.lastDBWrite == nil {
                DB.shared.insert(key: moduleKey, value: value)
                self.lastDBWrite = Date()
            }
        }
    }
    
    open func read() {}
    open func setup() {}
    open func terminate() {}

    // read() is not reentrant: readers keep state between samples (previous values, buffers).
    // The repeater and the dispatches in start() fire on different queues, and a read() slower
    // than the interval overlaps the next tick, so drop a scheduled read while one is in flight.
    private func readIfIdle() {
        self.readLock.lock()
        if self.reading {
            self.readLock.unlock()
            return
        }
        self.reading = true
        self.readLock.unlock()

        defer {
            self.readLock.lock()
            self.reading = false
            self.readLock.unlock()
        }

        self.read()
    }

    // Guarded entry point for callers outside the scheduler (e.g. settings callbacks that
    // want an immediate refresh). Runs off the main thread and serialises with the repeater
    // through readIfIdle(), so a manual read can never overlap a scheduled read of the same
    // reader — which is what corrupted per-reader state (Net's `previous`, CPU's prevCpuInfo
    // pointer, Disk's caches). If a read is already in flight the refresh is skipped and the
    // next scheduled tick picks it up.
    public func requestRead() {
        DispatchQueue.global(qos: .background).async { [weak self] in
            self?.readIfIdle()
        }
    }

    private func recordHistory(_ value: T) {
        guard self.history, self.active else { return }
        
        self.historyQueue.sync {
            guard self.active else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let date = Date()
            let interval = self.interval ?? Double(self.defaultInterval)
            let previous = self.lastHistoryRead
            self.lastHistoryRead = (now, date)
            guard let previous else { return }
            
            let elapsed = now - previous.uptime
            guard elapsed > 0, elapsed <= interval * 3 else { return }
            guard abs(date.timeIntervalSince(previous.date) - elapsed) < max(interval, 1) else { return }
            
            if let sample = value as? HistoryValues {
                DB.shared.recordHistory(key: self.moduleKey, value: sample.historyValues, at: date, duration: elapsed)
            } else {
                DB.shared.recordHistory(key: self.moduleKey, value: value, at: date, duration: elapsed)
            }
        }
    }
    
    open func start() {
        if (self.popup || self.preview || self.sleep) && self.locked {
            DispatchQueue.global(qos: .background).async {
                self.readIfIdle()
            }
            return
        }
        
        self.active = true
        self.alignQueue.sync {
            if self.alignToSecondBoundary {
                if self.repeatTask == nil {
                    self.startAlignedRepeater()
                } else {
                    self.repeatTask?.start()
                }
            } else if !self.initlizalized {
                self.startNormalRepeater()
                DispatchQueue.global(qos: .background).async { self.readIfIdle() }
                self.repeatTask?.start()
                self.initlizalized = true
            } else {
                self.repeatTask?.start()
            }
        }
    }
    
    open func pause() {
        self.alignQueue.sync {
            self.alignGeneration &+= 1
            self.repeatTask?.pause()
        }
        self.active = false
        self.historyQueue.sync { self.lastHistoryRead = nil }
    }
    
    open func stop() {
        self.alignQueue.sync {
            self.alignGeneration &+= 1
            self.repeatTask?.pause()
            self.repeatTask = nil
            self.initlizalized = false
        }
        self.active = false
        self.historyQueue.sync { self.lastHistoryRead = nil }
    }
    
    public func setInterval(_ value: Int) {
        debug("Set update interval: \(value) sec", log: self.log)
        self.interval = Double(value)
        
        self.alignQueue.sync {
            if self.alignToSecondBoundary {
                self.alignGeneration &+= 1
                self.repeatTask?.pause()
                self.repeatTask = nil
                if self.active {
                    self.startAlignedRepeater()
                }
            } else {
                self.repeatTask?.reset(seconds: value, restart: self.active)
            }
        }
    }
    
    public func save(_ value: T) {
        DB.shared.insert(key: self.moduleKey, value: value, force: true)
    }
    
    private func delayToNextSecondBoundary() -> TimeInterval {
        let now = Date().addingTimeInterval(self.alignOffset)
        let fractional = now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1.0)
        let baseDelay = (fractional == 0) ? 0.0 : (1.0 - fractional)
        let safety: TimeInterval = 0.005 // 5ms past the boundary
        return baseDelay + safety
    }
    
    private func startNormalRepeater() {
        guard let interval = self.interval, self.repeatTask == nil else { return }
        
        if !self.popup && !self.preview {
            debug("Set up update interval: \(Int(interval)) sec", log: self.log)
        }
        
        self.repeatTask = Repeater(seconds: Int(interval)) { [weak self] in
            self?.readIfIdle()
        }
    }

    private func startAlignedRepeater() {
        guard let interval = self.interval, self.repeatTask == nil else { return }
        
        if !self.popup && !self.preview {
            debug("Set up update interval: \(Int(interval)) sec (aligned)", log: self.log)
        }
        
        self.alignGeneration &+= 1
        let generation = self.alignGeneration
        self.alignQueue.asyncAfter(deadline: .now() + self.delayToNextSecondBoundary()) { [weak self] in
            guard let self, self.alignGeneration == generation, self.repeatTask == nil else { return }
            
            DispatchQueue.global(qos: .background).async { self.readIfIdle() }
            self.repeatTask = Repeater(seconds: Int(interval)) { [weak self] in
                self?.readIfIdle()
            }
            self.repeatTask?.start()
        }
    }
    
    public func sleepMode(state: Bool) {
        guard state != self.sleep else { return }
        
        debug("Sleep mode: \(state ? "on" : "off")", log: self.log)
        self.sleep = state
        
        if state {
            if self.locked {
                self.pause()
            }
        } else {
            self.start()
        }
    }
}

extension Reader: Reader_p {
    public func lock() {
        self.locked = true
    }
    
    public func unlock() {
        self.locked = false
    }
}
