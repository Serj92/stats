//
//  popup.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal class Popup: PopupWrapper {
    private let chartHistory = LineChartData(capacity: 180)
    private let dashboardHeight: CGFloat = 90
    private let chartHeight: CGFloat = 120 + Constants.Popup.separatorHeight + Constants.Popup.spacing*2
    private var detailsHeight: CGFloat {
        get {
            var count: CGFloat = isARM ? 4 : 6
            if SystemKit.shared.device.info.cpu?.eCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.sCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.pCores != nil {
                count += 1
            }
            return (22*count) + Constants.Popup.separatorHeight
        }
    }
    private let averageHeight: CGFloat = (22*3) + Constants.Popup.separatorHeight
    private var frequencyHeight: CGFloat {
        get {
            var count: CGFloat = 1
            if SystemKit.shared.device.info.cpu?.eCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.sCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.pCores != nil {
                count += 1
            }
            return (22*count) + Constants.Popup.separatorHeight
        }
    }
    private let processHeight: CGFloat = 22
    // Manual fan-boost levels written to the fun-fan-control `boost` flag file. Ordered top-to-bottom
    // in the popup; single-select with the option to clear (temperature curve resumes control).
    private let fanControlLevels: [(level: Int, label: String)] = [
        (100, "Fan speed 100%"),
        (50, "Fan speed 50%"),
        (25, "Fan speed 25%")
    ]
    // +1 row for the live "current speed" readout below the level toggles.
    private var fanControlHeight: CGFloat { CGFloat(22 * (self.fanControlLevels.count + 1)) + Constants.Popup.separatorHeight }

    private var systemField: NSTextField? = nil
    private var userField: NSTextField? = nil
    private var idleField: NSTextField? = nil
    private var shedulerLimitField: NSTextField? = nil
    private var speedLimitField: NSTextField? = nil
    private var eCoresField: NSTextField? = nil
    private var pCoresField: NSTextField? = nil
    private var sCoresField: NSTextField? = nil
    private var uptimeField: NSTextField? = nil
    private var average1Field: NSTextField? = nil
    private var average5Field: NSTextField? = nil
    private var average15Field: NSTextField? = nil
    private var coresFreqField: NSTextField? = nil
    private var eCoresFreqField: NSTextField? = nil
    private var pCoresFreqField: NSTextField? = nil
    private var sCoresFreqField: NSTextField? = nil
    private var eCoresFreqColorView: NSView? = nil
    private var pCoresFreqColorView: NSView? = nil
    private var sCoresFreqColorView: NSView? = nil
    
    private var systemColorView: NSView? = nil
    private var userColorView: NSView? = nil
    private var idleColorView: NSView? = nil
    private var eCoresColorView: NSView? = nil
    private var pCoresColorView: NSView? = nil
    private var sCoresColorView: NSView? = nil
    
    private var chartPrefSection: PreferencesSection? = nil
    private var sliderView: NSView? = nil
    private var fanControlView: NSView? = nil
    private var fanBoostSwitches: [NSSwitch] = []
    private var fanStatusField: ValueField? = nil

    private var lineChart: LineChartView? = nil
    private var columnChart: ColumnChartView? = nil
    private var circle: PieChartView? = nil
    private var temperatureCircle: PieChartView? = nil
    private var frequencyCircle: PieChartView? = nil
    
    private let processCache = PopupCache<[TopProcess]>()
    private let loadCache = PopupCache<CPU_Load>()
    private let temperatureCache = PopupCache<Double>()
    private let frequencyCache = PopupCache<CPU_Frequency>()
    private let limitCache = PopupCache<CPU_Limit>()
    private let averageCache = PopupCache<CPU_AverageLoad>()
    
    private var processes: ProcessesView? = nil
    private var maxFreq: Double = 0
    private var lineChartHistory: Int = 180
    private var lineChartScale: Scale = .none
    private var lineChartFixedScale: Double = 1
    
    private var systemColorState: SColor = .secondRed
    private var systemColor: NSColor { self.systemColorState.additional as? NSColor ?? NSColor.systemRed }
    private var userColorState: SColor = .secondBlue
    private var userColor: NSColor { self.userColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var idleColorState: SColor = .lightGray
    private var idleColor: NSColor { self.idleColorState.additional as? NSColor ?? NSColor.lightGray }
    private var chartColorState: SColor = .systemAccent
    private var chartColor: NSColor { self.chartColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var eCoresColorState: SColor = .teal
    private var eCoresColor: NSColor { self.eCoresColorState.additional as? NSColor ?? NSColor.systemTeal }
    // core topology is fixed at runtime; cache id -> type once to avoid an O(cores²) lookup per tick
    private lazy var coreTypeByID: [Int: coreType] = {
        var map: [Int: coreType] = [:]
        SystemKit.shared.device.info.cpu?.cores?.forEach { map[Int($0.id)] = $0.type }
        return map
    }()
    private var pCoresColorState: SColor = .indigo
    private var pCoresColor: NSColor { self.pCoresColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var sCoresColorState: SColor = .orange
    private var sCoresColor: NSColor { self.sCoresColorState.additional as? NSColor ?? NSColor.systemOrange }
    
    private var processesView: NSView? = nil
    
    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }
    private var processesHeight: CGFloat {
        (self.processHeight*CGFloat(self.numberOfProcesses)) + (self.numberOfProcesses == 0 ? 0 : Constants.Popup.separatorHeight + 22)
    }
    private var uptimeValue: String {
        let form = DateComponentsFormatter()
        form.maximumUnitCount = 2
        form.unitsStyle = .full
        form.allowedUnits = [.day, .hour, .minute]
        var value = localizedString("Unknown")
        if let bootDate = SystemKit.shared.device.bootDate {
            if let duration = form.string(from: bootDate, to: Date()) {
                value = duration
            }
        }
        return value
    }
    
    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))
        
        self.systemColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_systemColor", defaultValue: self.systemColorState.key))
        self.userColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_userColor", defaultValue: self.userColorState.key))
        self.idleColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_idleColor", defaultValue: self.idleColorState.key))
        self.chartColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_chartColor", defaultValue: self.chartColorState.key))
        self.eCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_eCoresColor", defaultValue: self.eCoresColorState.key))
        self.pCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_pCoresColor", defaultValue: self.pCoresColorState.key))
        self.sCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_sCoresColor", defaultValue: self.sCoresColorState.key))
        self.lineChartHistory = Store.shared.int(key: "\(self.title)_lineChartHistory", defaultValue: self.lineChartHistory)
        self.chartHistory.resize(self.lineChartHistory)
        self.lineChartScale = Scale.fromString(Store.shared.string(key: "\(self.title)_lineChartScale", defaultValue: self.lineChartScale.key))
        self.lineChartFixedScale = Double(Store.shared.int(key: "\(self.title)_lineChartFixedScale", defaultValue: 100)) / 100
    }
    
    public override func loadContent() {
        // Two-column layout: split sections across a left and right column so the popup is roughly
        // half as tall as the old single stack. Columns are fixed 264pt; the popup is 2×264 + gap.
        self.makeTwoColumns()
        
        // Sections in reading order; the balancer decides where the columns split. "Frequency" is
        // absent on purpose — it only exists once a frequency reading is cached (renderFrequency).
        self.setSections([
            self.initDashboard(),
            self.initChart(),
            self.initDetails(),
            self.initFanControl(),
            self.initAverage(),
            self.initProcesses()
        ])
        self.layoutColumns()
        self.replay(self.frequencyCache, render: self.renderFrequency)
    }
    
    public override func unloadContent() {
        self.systemField = nil
        self.userField = nil
        self.idleField = nil
        self.shedulerLimitField = nil
        self.speedLimitField = nil
        self.eCoresField = nil
        self.pCoresField = nil
        self.sCoresField = nil
        self.uptimeField = nil
        self.average1Field = nil
        self.average5Field = nil
        self.average15Field = nil
        self.coresFreqField = nil
        self.eCoresFreqField = nil
        self.pCoresFreqField = nil
        self.sCoresFreqField = nil
        self.eCoresFreqColorView = nil
        self.pCoresFreqColorView = nil
        self.sCoresFreqColorView = nil
        self.systemColorView = nil
        self.userColorView = nil
        self.idleColorView = nil
        self.eCoresColorView = nil
        self.pCoresColorView = nil
        self.sCoresColorView = nil
        self.lineChart = nil
        self.columnChart = nil
        self.circle = nil
        self.temperatureCircle = nil
        self.frequencyCircle = nil
        self.processes = nil
        self.processesView = nil
        self.fanControlView = nil
        self.fanBoostSwitches = []
        self.fanStatusField = nil
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func updateLayer() {
        self.lineChart?.display()
    }
    
    public override func appear() {
        self.uptimeField?.stringValue = self.uptimeValue
        self.syncFanBoostSwitches()
        self.refreshFanStatus()
        self.replay(self.loadCache, render: self.renderLoad)
        self.replay(self.temperatureCache, render: self.renderTemperature)
        self.replay(self.frequencyCache, render: self.renderFrequency)
        self.replay(self.limitCache, render: self.renderLimit)
        self.replay(self.averageCache, render: self.renderAverage)
        self.replay(self.processCache, render: self.renderProcesses)
    }
    
    public override func disappear() {
        self.processes?.setLock(false)
    }
    
    private func initDashboard() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.dashboardHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        
        let usageSize = self.dashboardHeight-20
        let usageX = (view.frame.width - usageSize)/2
        
        let usage = NSView(frame: NSRect(x: usageX, y: (view.frame.height - usageSize)/2, width: usageSize, height: usageSize))
        let temperature = NSView(frame: NSRect(x: (usageX - 50)/2, y: (view.frame.height - 50)/2 - 3, width: 50, height: 50))
        let frequency = NSView(frame: NSRect(x: (usageX+usageSize) + (usageX - 50)/2, y: 0, width: 50, height: self.dashboardHeight))
        
        self.circle = PieChartView(frame: NSRect(x: 0, y: 0, width: usage.frame.width, height: usage.frame.height), segments: [], drawValue: true)
        self.circle!.toolTip = localizedString("CPU usage")
        usage.addSubview(self.circle!)
        
        self.temperatureCircle = PieChartView(frame: NSRect(x: 0, y: 0, width: temperature.frame.width, height: temperature.frame.height))
        self.temperatureCircle!.toolTip = localizedString("CPU temperature")
        (self.temperatureCircle! as NSView).isHidden = true
        temperature.addSubview(self.temperatureCircle!)
        
        self.frequencyCircle = PieChartView(frame: NSRect(x: 0, y: 0, width: frequency.frame.width, height: frequency.frame.height))
        self.frequencyCircle!.toolTip = localizedString("CPU frequency")
        (self.frequencyCircle! as NSView).isHidden = true
        frequency.addSubview(self.frequencyCircle!)
        
        view.addSubview(temperature)
        view.addSubview(usage)
        view.addSubview(frequency)
        
        return view
    }
    
    private func initChart() -> NSView {
        let view: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.chartHeight))
        let sectionHeight = view.heightAnchor.constraint(equalToConstant: self.chartHeight)
        sectionHeight.isActive = true
        view.orientation = .vertical
        view.spacing = Constants.Popup.spacing

        let separator = separatorView(localizedString("Usage history"), origin: NSPoint(x: 0, y: 0), width: Constants.Popup.width)

        let lineChartBase: CGFloat = 70
        var lineChartHeight: NSLayoutConstraint? = nil
        let lineChartContainer: NSView = {
            let box: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: lineChartBase))
            let h = box.heightAnchor.constraint(equalToConstant: lineChartBase)
            h.isActive = true
            lineChartHeight = h
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor.lightGray.withAlphaComponent(0.1).cgColor
            box.layer?.cornerRadius = Constants.Popup.radius

            let chartFrame = NSRect(x: 1, y: 0, width: box.frame.width - 2, height: box.frame.height)
            self.lineChart = LineChartView(frame: chartFrame, scale: self.lineChartScale, fixedScale: self.lineChartFixedScale, history: self.chartHistory)
            self.lineChart?.setColor(self.chartColor)
            self.lineChart?.autoresizingMask = [.width, .height]
            box.addSubview(self.lineChart!)

            return box
        }()
        
        view.addArrangedSubview(separator)
        view.addArrangedSubview(lineChartContainer)
        
        if let cores = SystemKit.shared.device.info.cpu?.logicalCores {
            let barChartContainer: NSView = {
                let box: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 50))
                box.heightAnchor.constraint(equalToConstant: box.frame.height).isActive = true
                box.wantsLayer = true
                box.layer?.backgroundColor = NSColor.lightGray.withAlphaComponent(0.1).cgColor
                box.layer?.cornerRadius = 3
                
                let chart = ColumnChartView(frame: NSRect(
                    x: Constants.Popup.spacing,
                    y: Constants.Popup.spacing,
                    width: view.frame.width - (Constants.Popup.spacing*2),
                    height: box.frame.height - (Constants.Popup.spacing*2)
                ), num: Int(cores))
                self.columnChart = chart
                
                box.addSubview(chart)
                
                return box
            }()
            view.addArrangedSubview(barChartContainer)
        }

        // The line chart is what soaks up the leftover height when this column comes up short — a
        // taller graph is a better use of the space than a gap. The per-core bars keep their size.
        self.setStretchable(view) { [weak self, weak view, weak lineChartContainer] extra in
            guard let self else { return }
            sectionHeight.constant = self.chartHeight + extra
            lineChartHeight?.constant = lineChartBase + extra
            lineChartContainer?.setFrameSize(NSSize(width: Constants.Popup.width, height: lineChartBase + extra))
            view?.setFrameSize(NSSize(width: Constants.Popup.width, height: self.chartHeight + extra))
        }

        return view
    }

    private func initDetails() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.detailsHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Details"), origin: NSPoint(
            x: 0,
            y: self.detailsHeight-Constants.Popup.separatorHeight
        ), width: Constants.Popup.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0
        
        (self.systemColorView, _, self.systemField) = popupWithColorRow(container, color: self.systemColor, title: "\(localizedString("System")):", value: "")
        (self.userColorView, _, self.userField) = popupWithColorRow(container, color: self.userColor, title: "\(localizedString("User")):", value: "")
        (self.idleColorView, _, self.idleField) = popupWithColorRow(container, color: self.idleColor.withAlphaComponent(0.5), title: "\(localizedString("Idle")):", value: "")
        
        if !isARM {
            self.shedulerLimitField = popupRow(container, title: "\(localizedString("Scheduler limit")):", value: "").1
            self.speedLimitField = popupRow(container, title: "\(localizedString("Speed limit")):", value: "").1
        }
        
        if SystemKit.shared.device.info.cpu?.eCores != nil {
            (self.eCoresColorView, _, self.eCoresField) = popupWithColorRow(container, color: self.eCoresColor, title: "\(localizedString("Efficiency cores")):", value: "")
        }
        if SystemKit.shared.device.info.cpu?.pCores != nil {
            (self.pCoresColorView, _, self.pCoresField) = popupWithColorRow(container, color: self.pCoresColor, title: "\(localizedString("Performance cores")):", value: "")
        }
        if SystemKit.shared.device.info.cpu?.sCores != nil {
            (self.sCoresColorView, _, self.sCoresField) = popupWithColorRow(container, color: self.sCoresColor, title: "\(localizedString("Super cores")):", value: "")
        }
        
        self.uptimeField = popupRow(container, title: "\(localizedString("Uptime")):", value: self.uptimeValue).1
        self.uptimeField?.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        
        view.addSubview(separator)
        view.addSubview(container)
        
        return view
    }
    
    private func initAverage() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.averageHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Average load"), origin: NSPoint(x: 0, y: self.averageHeight-Constants.Popup.separatorHeight), width: Constants.Popup.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0
        
        self.average1Field = popupRow(container, title: "\(localizedString("1 minute")):", value: "").1
        self.average5Field = popupRow(container, title: "\(localizedString("5 minutes")):", value: "").1
        self.average15Field = popupRow(container, title: "\(localizedString("15 minutes")):", value: "").1
        
        view.addSubview(separator)
        view.addSubview(container)
        
        return view
    }
    
    // MARK: - Fan control (fun-fan-control boost toggle)
    //
    // A convenience switch that flips the external `fun-fan-control` daemon between its
    // temperature curve and forced full speed. It only writes a flag file that the daemon
    // polls every tick — no root, no SMC access from Stats. The section is hidden unless
    // fun-fan-control is installed. Path is hardcoded on purpose (personal setup).
    private var fancurvedDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fancurved")
    }
    private var fanBoostURL: URL { self.fancurvedDir.appendingPathComponent("boost") }
    private var fanStatusURL: URL { self.fancurvedDir.appendingPathComponent("status") }
    private var isFanControlInstalled: Bool {
        FileManager.default.fileExists(atPath: self.fancurvedDir.path)
    }
    // Current manual level decoded from the boost flag file: nil when the file is absent (curve in
    // control), otherwise the written percentage. An empty file maps to 100% for backward
    // compatibility with the original existence-only flag.
    private var currentFanBoostLevel: Int? {
        guard let data = try? Data(contentsOf: self.fanBoostURL) else { return nil }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return 100 }
        return Int(raw)
    }

    private func initFanControl() -> NSView {
        guard self.isFanControlInstalled else {
            let v = NSView()
            self.fanControlView = v
            return v
        }

        self.fanBoostSwitches = []
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.fanControlHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Fans"), origin: NSPoint(
            x: 0,
            y: self.fanControlHeight-Constants.Popup.separatorHeight
        ), width: Constants.Popup.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0

        let activeLevel = self.currentFanBoostLevel
        for item in self.fanControlLevels {
            let row: NSView = NSView(frame: NSRect(x: 0, y: 0, width: container.frame.width, height: 22))
            row.heightAnchor.constraint(equalToConstant: row.bounds.height).isActive = true

            let labelView: LabelField = LabelField(frame: NSRect(x: 0, y: (22-16)/2, width: row.frame.width - 60, height: 16), localizedString(item.label))

            let toggle = NSSwitch()
            toggle.controlSize = .mini
            toggle.tag = item.level
            toggle.state = activeLevel == item.level ? .on : .off
            toggle.target = self
            toggle.action = #selector(self.toggleFanBoost)
            toggle.sizeToFit()
            toggle.frame = NSRect(x: row.frame.width - toggle.frame.width - 4, y: (22-toggle.frame.height)/2, width: toggle.frame.width, height: toggle.frame.height)
            toggle.autoresizingMask = [.minXMargin]
            self.fanBoostSwitches.append(toggle)

            row.addSubview(labelView)
            row.addSubview(toggle)
            container.addArrangedSubview(row)
        }

        // Live readout of the actual applied speed (published by the daemon). Explains the floor:
        // if you picked 25% but it's hot, this shows the higher speed the curve is really running.
        let (_, statusValue, _) = popupRow(container, title: localizedString("Current speed"), value: "—")
        self.fanStatusField = statusValue
        self.refreshFanStatus()

        view.addSubview(separator)
        view.addSubview(container)
        self.fanControlView = view
        return view
    }

    // Read the daemon's live status file and show current fan RPM + effective %. Cheap — a ~20-byte
    // read on the popup's existing per-tick heartbeat, only while visible. Missing/stale (daemon not
    // reporting) → "—". Format written by the daemon: "<pct> <rpm0,rpm1,…> <driver>".
    private func refreshFanStatus() {
        guard let field = self.fanStatusField else { return }
        guard let data = try? Data(contentsOf: self.fanStatusURL),
              let mtime = try? self.fanStatusURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              Date().timeIntervalSince(mtime) < 6 else {
            field.stringValue = "—"
            return
        }
        let parts = String(decoding: data, as: UTF8.self).split(separator: " ")
        guard parts.count >= 2, let pct = Int(parts[0]) else {
            field.stringValue = "—"
            return
        }
        let rpms = parts[1].split(separator: ",").compactMap { Int($0) }
        let rpmStr: String
        if rpms.isEmpty {
            rpmStr = ""
        } else if rpms.allSatisfy({ $0 == rpms[0] }) {
            rpmStr = "\(rpms[0])"
        } else {
            rpmStr = rpms.map(String.init).joined(separator: "/")
        }
        field.stringValue = rpmStr.isEmpty ? "\(pct)%" : "\(rpmStr) rpm · \(pct)%"
    }

    // Reflect the flag file onto the switches: at most one is on, matching the written level; none
    // when the file is absent or holds an unrecognised value.
    private func syncFanBoostSwitches() {
        let level = self.currentFanBoostLevel
        for toggle in self.fanBoostSwitches {
            toggle.state = toggle.tag == level ? .on : .off
        }
    }

    // Single-select with clear: turning a level on writes it and switches the others off; turning
    // the active one off removes the flag file, handing control back to the temperature curve.
    @objc private func toggleFanBoost(_ sender: NSSwitch) {
        let fm = FileManager.default
        if sender.state == .on {
            for toggle in self.fanBoostSwitches where toggle !== sender {
                toggle.state = .off
            }
            try? fm.createDirectory(at: self.fancurvedDir, withIntermediateDirectories: true)
            try? Data("\(sender.tag)".utf8).write(to: self.fanBoostURL)
        } else {
            try? fm.removeItem(at: self.fanBoostURL)
        }
        // Snappy feedback: re-read now (the daemon republishes the new speed within a tick, and the
        // per-load heartbeat keeps it current after that).
        self.refreshFanStatus()
    }

    private func initFrequency() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.frequencyHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Frequency"), origin: NSPoint(x: 0, y: self.frequencyHeight-Constants.Popup.separatorHeight), width: Constants.Popup.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0
        
        self.coresFreqField = popupRow(container, title: "\(localizedString("All cores")):", value: "").1
        
        if isARM {
            if SystemKit.shared.device.info.cpu?.eCores != nil {
                (self.eCoresFreqColorView, _, self.eCoresFreqField) = popupWithColorRow(container, color: self.eCoresColor, title: "\(localizedString("Efficiency cores")):", value: "")
            }
            if SystemKit.shared.device.info.cpu?.pCores != nil {
                (self.pCoresFreqColorView, _, self.pCoresFreqField) = popupWithColorRow(container, color: self.pCoresColor, title: "\(localizedString("Performance cores")):", value: "")
            }
            if SystemKit.shared.device.info.cpu?.sCores != nil {
                (self.sCoresFreqColorView, _, self.sCoresFreqField) = popupWithColorRow(container, color: self.sCoresColor, title: "\(localizedString("Super cores")):", value: "")
            }
        }
        
        view.addSubview(separator)
        view.addSubview(container)
        
        return view
    }
    
    private func initProcesses() -> NSView {
        if self.numberOfProcesses == 0 {
            let v = NSView()
            self.processesView = v
            return v
        }
        
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.processesHeight))
        // Without this the section has no height as far as auto layout is concerned: the column
        // treats it as empty and its frame-positioned rows spill from the bottom edge upwards,
        // leaving a hole above them.
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Top processes"), origin: NSPoint(x: 0, y: self.processesHeight-Constants.Popup.separatorHeight), width: Constants.Popup.width)
        let container: ProcessesView = ProcessesView(
            frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: separator.frame.origin.y),
            values: [(localizedString("Usage"), nil)],
            n: self.numberOfProcesses
        )
        self.processes = container
        
        view.addSubview(separator)
        view.addSubview(container)
        
        self.processesView = view
        return view
    }
    
    public func loadCallback(_ value: CPU_Load) {
        let date = Date()
        self.apply(value, to: self.loadCache, render: self.renderLoad)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let sample = DoubleValue(value.totalUsage, at: date)
            self.chartHistory.append(sample)
            self.lineChart?.historyUpdated()
            // This callback arrives on a background reader thread. NSView.window and NSTextField
            // mutation must happen on the main thread — off-main, self.window reads nil so the
            // status never refreshed after appear().
            if self.window?.isVisible == true {
                self.refreshFanStatus()
            }
        }
    }
    
    private func renderLoad(_ value: CPU_Load) {
        self.systemField?.stringValue = "\(Int(value.systemLoad.rounded(toPlaces: 2) * 100))%"
        self.userField?.stringValue = "\(Int(value.userLoad.rounded(toPlaces: 2) * 100))%"
        self.idleField?.stringValue = "\(Int(value.idleLoad.rounded(toPlaces: 2) * 100))%"
        
        self.circle?.toolTip = "\(localizedString("CPU usage")): \(Int(value.totalUsage.rounded(toPlaces: 2) * 100))%"
        self.circle?.setValue(value.totalUsage)
        self.circle?.setSegments([
            ColorValue(value.systemLoad, color: self.systemColor),
            ColorValue(value.userLoad, color: self.userColor)
        ])
        self.circle?.setNonActiveSegmentColor(self.idleColor)
        self.circle?.needsDisplay = true
        
        if let field = self.eCoresField, let usage = value.usageECores {
            field.stringValue = "\(Int(usage * 100))%"
        }
        if let field = self.pCoresField, let usage = value.usagePCores {
            field.stringValue = "\(Int(usage * 100))%"
        }
        if let field = self.sCoresField, let usage = value.usageSCores {
            field.stringValue = "\(Int(usage * 100))%"
        }
        
        var usagePerCore: [ColorValue] = []
        if !self.coreTypeByID.isEmpty {
            for i in 0..<value.usagePerCore.count {
                let type = self.coreTypeByID[i]
                let color = type == .efficiency ? self.eCoresColor : type == .super ? self.sCoresColor : self.pCoresColor
                usagePerCore.append(ColorValue(value.usagePerCore[i], color: color))
            }
        } else {
            for i in 0..<value.usagePerCore.count {
                usagePerCore.append(ColorValue(value.usagePerCore[i], color: NSColor.systemBlue))
            }
        }
        self.columnChart?.setValues(usagePerCore)
        self.columnChart?.needsDisplay = true

        self.lineChart?.needsDisplay = true
    }
    
    public func temperatureCallback(_ value: Double?) {
        guard let value else { return }
        self.apply(value, to: self.temperatureCache, render: self.renderTemperature)
    }
    
    private func renderTemperature(_ value: Double) {
        if let view = self.temperatureCircle, (view as NSView).isHidden {
            view.isHidden = false
        }
        
        self.temperatureCircle?.toolTip = "\(localizedString("CPU temperature")): \(temperature(value))"
        self.temperatureCircle?.setValue(value/100)
        self.temperatureCircle?.setText(temperature(value))
        self.temperatureCircle?.needsDisplay = true
    }
    
    public func frequencyCallback(_ value: CPU_Frequency?) {
        guard let value else { return }
        self.apply(value, to: self.frequencyCache, render: self.renderFrequency)
    }
    
    private func renderFrequency(_ value: CPU_Frequency) {
        if self.coresFreqField == nil {
            // Canonical order: after the fan-control section, before "Average load".
            self.insertSection(self.initFrequency(), at: 4)
            self.layoutColumns()
        }
        if let view = self.frequencyCircle, (view as NSView).isHidden {
            view.isHidden = false
        }
        
        if let v = value.value {
            if v > self.maxFreq {
                self.maxFreq = v
            }
            
            self.coresFreqField?.stringValue = "\(Int(v)) MHz"
            if let circle = self.frequencyCircle {
                circle.setValue((100*v)/self.maxFreq)
                circle.setText("\((v/1000).rounded(toPlaces: 2))")
                circle.toolTip = "\(localizedString("CPU frequency")): \(Int(v)) MHz - \(((100*v)/self.maxFreq).rounded(toPlaces: 2))%"
                circle.needsDisplay = true
            }
        }
        
        if let v = value.eCore {
            self.eCoresFreqField?.stringValue = "\(Int(v)) MHz"
        }
        if let v = value.pCore {
            self.pCoresFreqField?.stringValue = "\(Int(v)) MHz"
        }
        if let v = value.sCore {
            self.sCoresFreqField?.stringValue = "\(Int(v)) MHz"
        }
    }
    
    public func processCallback(_ list: [TopProcess]?) {
        guard let list else { return }
        self.apply(list, to: self.processCache, render: self.renderProcesses)
    }
    
    private func renderProcesses(_ list: [TopProcess]) {
        if list.count != self.processes?.count { self.processes?.clear() }
        
        for i in 0..<list.count {
            let process = list[i]
            self.processes?.set(i, process, ["\(process.usage)%"])
        }
    }
    
    public func numberOfProcessesUpdated() {
        if self.processes?.count == self.numberOfProcesses { return }
        
        DispatchQueue.main.async(execute: {
            guard self.contentLoaded else { return }
            if let old = self.processesView {
                self.removeSection(old)
                old.removeFromSuperview()
            }
            self.processesView = nil
            self.processes = nil
            self.appendSection(self.initProcesses())
            self.processCache.initialized = false
            self.layoutColumns()
        })
    }
    
    public func limitCallback(_ value: CPU_Limit?) {
        guard let value else { return }
        self.apply(value, to: self.limitCache, render: self.renderLimit)
    }
    
    private func renderLimit(_ value: CPU_Limit) {
        self.shedulerLimitField?.stringValue = "\(value.scheduler)%"
        self.speedLimitField?.stringValue = "\(value.speed)%"
    }
    
    public func averageCallback(_ value: CPU_AverageLoad?) {
        guard let value else { return }
        self.apply(value, to: self.averageCache, render: self.renderAverage)
    }
    
    private func renderAverage(_ value: CPU_AverageLoad) {
        self.average1Field?.stringValue = "\(value.load1)"
        self.average5Field?.stringValue = "\(value.load5)"
        self.average15Field?.stringValue = "\(value.load15)"
    }
    
    // MARK: - Settings
    
    public override func settings() -> NSView? {
        let view = SettingsContainerView()
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Keyboard shortcut"), component: KeyboardShartcutView(
                callback: self.setKeyboardShortcut,
                value: self.keyboardShortcut
            ))
        ]))
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("System color"), component: self.colorSelectView(
                action: #selector(self.toggleSystemColor),
                items: SColor.allColors,
                selected: self.systemColorState.key
            )),
            PreferencesRow(localizedString("User color"), component: self.colorSelectView(
                action: #selector(self.toggleUserColor),
                items: SColor.allColors,
                selected: self.userColorState.key
            )),
            PreferencesRow(localizedString("Idle color"), component: self.colorSelectView(
                action: #selector(self.toggleIdleColor),
                items: SColor.allColors,
                selected: self.idleColorState.key
            ))
        ]))
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Efficiency cores color"), component: self.colorSelectView(
                action: #selector(self.toggleECoresColor),
                items: SColor.allColors,
                selected: self.eCoresColorState.key
            )),
            PreferencesRow(localizedString("Performance cores color"), component: self.colorSelectView(
                action: #selector(self.togglePCoresColor),
                items: SColor.allColors,
                selected: self.pCoresColorState.key
            )),
            PreferencesRow(localizedString("Super cores color"), component: self.colorSelectView(
                action: #selector(self.toggleSCoresColor),
                items: SColor.allColors,
                selected: self.sCoresColorState.key
            ))
        ]))
        
        self.sliderView = self.sliderView(
            action: #selector(self.toggleLineChartFixedScale),
            value: Int(self.lineChartFixedScale * 100),
            initialValue: "\(Int(self.lineChartFixedScale * 100)) %"
        )
        self.chartPrefSection = PreferencesSection([
            PreferencesRow(localizedString("Chart color"), component: self.colorSelectView(
                action: #selector(self.toggleChartColor),
                items: SColor.allColors,
                selected: self.chartColorState.key
            )),
            PreferencesRow(localizedString("Chart history"), component: self.selectView(
                action: #selector(self.toggleLineChartHistory),
                items: LineChartHistory,
                selected: "\(self.lineChartHistory)"
            )),
            PreferencesRow(localizedString("Main chart scaling"), component: self.selectView(
                action: #selector(self.toggleLineChartScale),
                items: Scale.allCases,
                selected: self.lineChartScale.key
            )),
            PreferencesRow(localizedString("Scale value"), component: self.sliderView!)
        ])
        view.addArrangedSubview(self.chartPrefSection!)
        self.chartPrefSection?.setRowVisibility(3, newState: self.lineChartScale == .fixed)
        
        return view
    }
    
    @objc private func toggleSystemColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.systemColorState = SColor.fromString(key, defaultValue: self.systemColorState)
        Store.shared.set(key: "\(self.title)_systemColor", value: self.systemColorState.key)
        self.systemColorView?.layer?.backgroundColor = (self.systemColorState.additional as? NSColor)?.cgColor
    }
    @objc private func toggleUserColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.userColorState = SColor.fromString(key, defaultValue: self.userColorState)
        Store.shared.set(key: "\(self.title)_userColor", value: self.userColorState.key)
        self.userColorView?.layer?.backgroundColor = (self.userColorState.additional as? NSColor)?.cgColor
    }
    @objc private func toggleIdleColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.idleColorState = SColor.fromString(key, defaultValue: self.idleColorState)
        Store.shared.set(key: "\(self.title)_idleColor", value: self.idleColorState.key)
        self.idleColorView?.layer?.backgroundColor = (self.idleColorState.additional as? NSColor)?.cgColor
    }
    @objc private func toggleChartColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.chartColorState = SColor.fromString(key, defaultValue: self.chartColorState)
        Store.shared.set(key: "\(self.title)_chartColor", value: self.chartColorState.key)
        if let color = self.chartColorState.additional as? NSColor {
            self.lineChart?.setColor(color)
        }
    }
    @objc private func toggleECoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.eCoresColorState = SColor.fromString(key, defaultValue: self.eCoresColorState)
        Store.shared.set(key: "\(self.title)_eCoresColor", value: self.eCoresColorState.key)
        if let color = (self.eCoresColorState.additional as? NSColor) {
            self.eCoresColorView?.layer?.backgroundColor = color.cgColor
            self.eCoresFreqColorView?.layer?.backgroundColor = color.cgColor
        }
    }
    @objc private func togglePCoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.pCoresColorState = SColor.fromString(key, defaultValue: self.pCoresColorState)
        Store.shared.set(key: "\(self.title)_pCoresColor", value: self.pCoresColorState.key)
        if let color = (self.pCoresColorState.additional as? NSColor) {
            self.pCoresColorView?.layer?.backgroundColor = color.cgColor
            self.pCoresFreqColorView?.layer?.backgroundColor = color.cgColor
        }
    }
    @objc private func toggleSCoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.sCoresColorState = SColor.fromString(key, defaultValue: self.sCoresColorState)
        Store.shared.set(key: "\(self.title)_sCoresColor", value: self.sCoresColorState.key)
        if let color = (self.sCoresColorState.additional as? NSColor) {
            self.sCoresColorView?.layer?.backgroundColor = color.cgColor
            self.sCoresFreqColorView?.layer?.backgroundColor = color.cgColor
        }
    }
    @objc private func toggleLineChartHistory(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.lineChartHistory = value
        self.chartHistory.resize(value)
        Store.shared.set(key: "\(self.title)_lineChartHistory", value: value)
        self.lineChart?.reinit(self.lineChartHistory)
    }
    @objc private func toggleLineChartScale(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == key }) else { return }
        self.chartPrefSection?.setRowVisibility(3, newState: value == .fixed)
        self.lineChartScale = value
        self.lineChart?.setScale(self.lineChartScale, fixedScale: self.lineChartFixedScale)
        Store.shared.set(key: "\(self.title)_lineChartScale", value: key)
        self.display()
    }
    @objc private func toggleLineChartFixedScale(_ sender: NSSlider) {
        let value = Int(sender.doubleValue)
        
        if let field = self.sliderView?.subviews.first(where: { $0 is NSTextField }), let view = field as? NSTextField {
            view.stringValue = "\(value) %"
        }
        
        self.lineChartFixedScale = sender.doubleValue / 100
        self.lineChart?.setScale(self.lineChartScale, fixedScale: self.lineChartFixedScale)
        Store.shared.set(key: "\(self.title)_lineChartFixedScale", value: value)
    }
}
