//
//  popup.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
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
    private let chartHeight: CGFloat = 90 + Constants.Popup.separatorHeight
    private let detailsHeight: CGFloat = (22*5) + Constants.Popup.separatorHeight
    
    private let loadCache = PopupCache<GPU_Info>()
    private let processesCache = PopupCache<[TopProcess]>()
    private var processes: ProcessesView? = nil
    private var processesView: NSView? = nil
    
    private var numberOfProcesses: Int {
        #if arch(arm64)
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
        #else
        0
        #endif
    }
    private var processesHeight: CGFloat {
        (22*CGFloat(self.numberOfProcesses)) + (self.numberOfProcesses == 0 ? 0 : Constants.Popup.separatorHeight + 22)
    }
    
    private var usageCircle: PieChartView? = nil
    private var memoryTile: NSTextField? = nil
    private var powerTile: NSTextField? = nil

    private var chart: LineChartView? = nil
    private var lineChartHistory: Int = 180
    private var lineChartScale: Scale = .none
    private var lineChartFixedScale: Double = 1
    
    private var modelField: NSTextField? = nil
    private var coresField: NSTextField? = nil
    private var utilizationField: NSTextField? = nil
    private var aneField: NSTextField? = nil
    private var fpsField: NSTextField? = nil
    
    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))
    }
    
    public override func loadContent() {
        // Two-column layout: the sections are handed over in reading order and the balancer decides
        // where the columns split, so the popup is roughly half as tall as the old single stack.
        self.makeTwoColumns()
        self.setSections([self.initDashboard(), self.initChart(), self.initDetails(), self.initProcesses()])
        self.layoutColumns()
    }
    
    public override func unloadContent() {
        self.processes = nil
        self.processesView = nil
        self.usageCircle = nil
        self.memoryTile = nil
        self.powerTile = nil
        self.chart = nil
        self.modelField = nil
        self.coresField = nil
        self.utilizationField = nil
        self.aneField = nil
        self.fpsField = nil
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func updateLayer() {
        self.chart?.display()
    }
    
    public override func appear() {
        self.replay(self.loadCache, render: self.renderLoad)
        self.replay(self.processesCache, render: self.renderProcesses)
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
        
        self.usageCircle = PieChartView(frame: NSRect(x: 0, y: 0, width: usage.frame.width, height: usage.frame.height), drawValue: true)
        self.usageCircle!.toolTip = localizedString("Utilization")
        usage.addSubview(self.usageCircle!)
        
        view.addSubview(usage)
        
        self.memoryTile = self.dashboardTile(view, x: 0, width: usageX, title: localizedString("Memory"))
        self.powerTile = self.dashboardTile(view, x: usageX + usageSize, width: view.frame.width - usageX - usageSize, title: localizedString("Power"))
        
        return view
    }
    
    // A value over its caption, centred in one side column of the dashboard.
    private func dashboardTile(_ view: NSView, x: CGFloat, width: CGFloat, title: String) -> NSTextField {
        let value = ValueField(frame: NSRect(x: x, y: 44, width: width, height: 20), "")
        value.alignment = .center
        value.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        
        let caption = LabelField(frame: NSRect(x: x, y: 28, width: width, height: 14), title, size: 11)
        caption.alignment = .center
        
        view.addSubview(value)
        view.addSubview(caption)
        return value
    }
    
    private func initChart() -> NSView  {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.chartHeight))
        let height = view.heightAnchor.constraint(equalToConstant: self.chartHeight)
        height.isActive = true
        let separator = separatorView(localizedString("Usage history"), origin: NSPoint(x: 0, y: self.chartHeight-Constants.Popup.separatorHeight), width: Constants.Popup.width)
        // Autoresizing keeps the pieces in place when the section is stretched: the separator stays
        // pinned to the top, the chart box below it takes all the extra height.
        separator.autoresizingMask = [.width, .minYMargin]
        let container: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: separator.frame.origin.y))
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.lightGray.withAlphaComponent(0.1).cgColor
        container.layer?.cornerRadius = Constants.Popup.radius

        let chartFrame = NSRect(x: 1, y: 0, width: view.frame.width - 2, height: container.frame.height)
        self.chart = LineChartView(frame: chartFrame, scale: self.lineChartScale, fixedScale: self.lineChartFixedScale, history: self.chartHistory)
        self.chart?.autoresizingMask = [.width, .height]
        container.addSubview(self.chart!)

        view.addSubview(separator)
        view.addSubview(container)

        // The usage graph is what soaks up the leftover height when this column comes up short —
        // a taller graph is a better use of the space than a gap.
        self.setStretchable(view) { [weak self, weak view] extra in
            guard let self else { return }
            height.constant = self.chartHeight + extra
            view?.setFrameSize(NSSize(width: Constants.Popup.width, height: self.chartHeight + extra))
        }

        return view
    }
    
    private func initDetails() -> NSView  {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.detailsHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Details"), origin: NSPoint(x: 0, y: self.detailsHeight-Constants.Popup.separatorHeight), width: Constants.Popup.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0
        
        self.modelField = popupRow(container, title: "\(localizedString("Model")):", value: "").1
        self.coresField = popupRow(container, title: "\(localizedString("Cores")):", value: localizedString("Unknown")).1
        self.utilizationField = popupRow(container, title: "\(localizedString("Utilization")):", value: "").1
        self.aneField = popupRow(container, title: "\(localizedString("ANE utilization")):", value: "").1
        self.fpsField = popupRow(container, title: "\("FPS"):", value: "").1
        
        view.addSubview(separator)
        view.addSubview(container)
        
        return view
    }
    
    private func initProcesses() -> NSView {
        if self.numberOfProcesses == 0 {
            let v = NSView()
            v.heightAnchor.constraint(equalToConstant: 0).isActive = true
            self.processesView = v
            return v
        }
        
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: self.processesHeight))
        view.heightAnchor.constraint(equalToConstant: self.processesHeight).isActive = true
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
    
    // MARK: - Callback
    
    public func processCallback(_ list: [TopProcess]?) {
        guard let list else { return }
        self.apply(list, to: self.processesCache, render: self.renderProcesses)
    }
    
    private func renderProcesses(_ list: [TopProcess]) {
        guard let view = self.processes else { return }
        
        for i in 0..<view.count {
            if list.indices.contains(i) {
                let process = list[i]
                view.set(i, process, [String(format: "%.1f%%", process.usage)])
            } else {
                view.set(i, nil, [])
            }
        }
    }
    
    public func numberOfProcessesUpdated() {
        guard self.contentLoaded else { return }
        if self.processes?.count == self.numberOfProcesses { return }
        
        if let old = self.processesView {
            self.removeSection(old)
            old.removeFromSuperview()
        }
        self.processesView = nil
        self.processes = nil
        self.appendSection(self.initProcesses())
        self.replay(self.processesCache, render: self.renderProcesses)
        self.layoutColumns()
    }
    
    public func loadCallback(_ value: GPU_Info) {
        let date = Date()
        self.apply(value, to: self.loadCache, render: self.renderLoad)
        DispatchQueue.main.async {
            if let utilization = value.utilization {
                let sample = DoubleValue(utilization, at: date)
                self.chartHistory.append(sample)
                self.chart?.historyUpdated()
            }
        }
    }
    
    private func renderLoad(_ value: GPU_Info) {
        self.modelField?.stringValue = value.model
        
        if let cores = value.cores {
            self.coresField?.stringValue = "\(cores)"
        }
        
        if let utilization = value.utilization {
            self.usageCircle?.toolTip = "\(localizedString("GPU utilization")): \(Int(utilization.rounded(toPlaces: 2) * 100))%"
            self.usageCircle?.setValue(utilization)
            self.usageCircle?.needsDisplay = true
            self.utilizationField?.stringValue = "\(Int(utilization*100))%"
        }
        if let memory = value.memory {
            self.memoryTile?.stringValue = Units(bytes: Int64(memory)).getReadableMemory(style: .memory)
        }
        self.powerTile?.stringValue = value.power.map { String(format: "%.2f W", $0) } ?? ""
        if let utilization = value.aneUtilization {
            self.aneField?.stringValue = "\(Int(utilization*100))%"
        }
        if let fps = value.fps {
            self.fpsField?.stringValue = "\(Int(fps.rounded()))"
        }

        self.chart?.needsDisplay = true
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
        
        return view
    }
}
