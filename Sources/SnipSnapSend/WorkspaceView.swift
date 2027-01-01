import SwiftUI

@MainActor
struct WorkspaceView: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            header.disabled(workspace.labelRequest != nil)
            Divider()
            if let tab = workspace.active {
                tools(tab).disabled(workspace.labelRequest != nil)
                Divider()
                tabs.disabled(workspace.labelRequest != nil)
                Divider()
                editor(tab)
            } else {
                welcome
            }
            Divider()
            footer.disabled(workspace.labelRequest != nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(item: $workspace.request) { request in
            CombineSheet(sources: request.sources, onCreate: workspace.addCombined)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { workspace.capture(.region) } label: {
                Label("Capture Region", systemImage: "viewfinder")
            }
            .buttonStyle(.borderedProminent)
            .help("Capture a region of the frozen screen (⇧⌘R)")
            Button { workspace.capture(.activeWindow) } label: {
                Label("Window", systemImage: "macwindow")
            }
            .help("Capture the active window")
            .accessibilityLabel("Capture Active Window")
            Menu("More") {
                captureAction(.repeatLast)
                    .disabled(!workspace.canRepeat)
                Divider()
                captureAction(.activeScreen)
                captureAction(.display)
                    .help("Capture an entire display (⇧⌘D)")
                captureAction(.window)
                Divider()
                captureAction(.fixed)
                captureAction(.freehand)
            }
            .frame(width: 74)
            .help("Repeat a capture or choose a screen, window or region")
            .accessibilityLabel("More capture options")
            Button { workspace.capture(.color) } label: {
                Label("Pick Color", systemImage: "eyedropper")
            }.help("Open the color picker (⇧⌘P). Click or press Enter to copy a pixel’s hex value.")
            Divider().frame(height: 21)
            Button(action: workspace.openFiles) { Label("Open", systemImage: "folder") }
                .help("Open images in new tabs (⌘O)")
            Button(action: workspace.combine) { Label("Combine", systemImage: "rectangle.on.rectangle") }
                .disabled(workspace.tabs.count < 2)
                .help("Select two or more images to combine (⌘K)")
            Spacer(minLength: 2)
            ViewThatFits(in: .horizontal) {
                exportActions
                exportActions.labelStyle(.iconOnly)
            }
            Divider().frame(height: 21)
            Button(action: workspace.deleteAll) { Label("Delete All", systemImage: "trash") }
                .disabled(workspace.tabs.isEmpty)
                .help("Close all tabs with a chance to save first")
        }
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 14).frame(height: 50)
    }

    private func captureAction(_ mode: FrozenCapture.Mode) -> some View {
        Button(mode.title) { workspace.capture(mode) }
    }

    private var exportActions: some View {
        HStack(spacing: 8) {
            Button(action: workspace.copyImage) { Label("Copy", systemImage: "doc.on.doc") }
                .help("Copy this image with edits (⌘C)")
            Button(action: workspace.saveActive) { Label("Save", systemImage: "square.and.arrow.down") }
                .help("Save this image as PNG (⌘S)")
        }
        .disabled(workspace.active == nil)
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            Image(nsImage: SnipSnapSendApp.icon)
                .resizable().scaledToFit().frame(width: 106, height: 106)
            Text("Snip Snap Send").font(.system(size: 27, weight: .bold))
            Text("Take a screenshot, open a file, or paste an image with ⌘V.\nEach image opens in its own editable tab.")
                .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
            HStack(spacing: 12) {
                Button("Capture Region") { workspace.capture(.region) }.buttonStyle(.borderedProminent)
                Button("Open Images…", action: workspace.openFiles)
            }.controlSize(.large).padding(.top, 7)
            Button("Try combining three sample images", action: workspace.showSamples)
                .buttonStyle(.link)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(workspace.tabs) { item in
                        tabButton(item).id(item.id)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(height: 48)
            .background(Color.primary.opacity(0.035))
            .onChange(of: workspace.activeID, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func tabButton(_ item: CaptureTab) -> some View {
        let current = item.id == workspace.activeID
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let increased = contrast == .increased
        let inactiveFill = Color.primary.opacity(increased ? 0.15 : 0.10)
        let inactiveEdge = Color.primary.opacity(increased ? 0.72 : 0.52)
        let selectedEdge = increased ? Color.primary : Color.accentColor
        return HStack(spacing: 6) {
            Button { workspace.activate(item.id) } label: {
                HStack(spacing: 7) {
                    Image(decorative: item.rendered, scale: 1)
                        .resizable().scaledToFit().frame(width: 33, height: 23)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    Text(item.title).fontWeight(current ? .semibold : .regular)
                        .truncationMode(.middle).lineLimit(1).frame(maxWidth: 136)
                    if item.dirty {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved")
                    }
                }
                .frame(height: 32).contentShape(Rectangle())
            }
            .help(item.title + (item.dirty ? " • Unsaved" : ""))
            .accessibilityAddTraits(current ? .isSelected : [])
            Button { workspace.close(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 20, height: 22).contentShape(Rectangle())
            }.help("Close \(item.title)").accessibilityLabel("Close \(item.title)")
        }
        .buttonStyle(.plain)
        .padding(.leading, 8).padding(.trailing, 4)
        .background(current ? Color(nsColor: .controlBackgroundColor) : inactiveFill, in: shape)
        .overlay {
            shape.strokeBorder(current ? selectedEdge : inactiveEdge, lineWidth: current ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(shape)
        .contextMenu {
            Button("Close Tab") { workspace.close(item.id) }
                .disabled(workspace.busy)
            Divider()
            Button("Close Tabs to the Left") { workspace.close(item.id, scope: .left) }
                .disabled(workspace.busy || workspace.tabs.first?.id == item.id)
            Button("Close Tabs to the Right") { workspace.close(item.id, scope: .right) }
                .disabled(workspace.busy || workspace.tabs.last?.id == item.id)
            Button("Close Other Tabs") { workspace.close(item.id, scope: .others) }
                .disabled(workspace.busy || workspace.tabs.count < 2)
        }
        .frame(height: 48)
    }

    private func tools(_ tab: CaptureTab) -> some View {
        HStack(spacing: 5) {
            ForEach(Tool.allCases, id: \.self) { tool in
                Button {
                    workspace.change(tab.id) {
                        $0.tool = tool
                        $0.selected = nil
                        if tool == .highlight { $0.ink = .gold }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tool.symbol).font(.system(size: 15, weight: .medium)).frame(height: 20)
                        Text(tool.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(tool == tab.tool ? Color.accentColor : Color.primary)
                    .frame(width: 52, height: 46)
                    .background(Color.accentColor.opacity(tool == tab.tool ? 0.13 : 0),
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(tool.hint)
                .accessibilityLabel(tool.rawValue)
                .accessibilityAddTraits(tool == tab.tool ? .isSelected : [])
            }
            Divider().frame(height: 26).padding(.horizontal, 5)
            palette(tab)
            Spacer(minLength: 4)
            Button(action: workspace.undo) { Image(systemName: "arrow.uturn.backward") }
                .help("Undo (⌘Z)").accessibilityLabel("Undo").disabled(!tab.canUndo)
            Button(action: workspace.redo) { Image(systemName: "arrow.uturn.forward") }
                .help("Redo (⇧⌘Z)").accessibilityLabel("Redo").disabled(!tab.canRedo)
        }.padding(.horizontal, 12).frame(height: 60)
    }

    private func palette(_ tab: CaptureTab) -> some View {
        let tool = tab.selection?.tool ?? tab.tool
        let ink = tab.selection?.ink ?? tab.ink
        let text = tool == .text
        let width = text ? (tab.selection?.fontSize ?? tab.fontSize) : (tab.selection?.width ?? tab.width)
        let hasWidth = [.arrow, .box, .step, .blur, .text].contains(tool)
        return HStack(spacing: 7) {
            InkPicker(selected: ink) { choice in
                workspace.change(tab.id) { document in
                    document.ink = choice
                    if var mark = document.selection {
                        mark.ink = choice
                        try document.apply(mark)
                    }
                }
            }
            .disabled(![Tool.arrow, .box, .step, .highlight, .text].contains(tool))
            Menu {
                ForEach(text ? LabelLayout.sizes : [2, 5, 9, 14], id: \.self) { value in
                    Button("\(value) px") {
                        workspace.change(tab.id) { document in
                            if text { document.fontSize = CGFloat(value) }
                            else { document.width = CGFloat(value) }
                            if var mark = document.selection {
                                if text { mark.fontSize = CGFloat(value) }
                                else { mark.width = CGFloat(value) }
                                try document.apply(mark)
                            }
                        }
                    }
                }
            } label: { Text("\(Int(width)) px") }
            .frame(width: 74).disabled(!hasWidth)
            .help(text ? "Text size" : "Stroke width, step size or blur strength")
        }
    }

    private func editor(_ tab: CaptureTab) -> some View {
        GeometryReader { geometry in
            let canvas = CanvasView(
                tab: tab,
                onSelect: { selection in workspace.change(tab.id) { $0.selected = selection } },
                onCommit: { mark in workspace.change(tab.id) { try $0.apply(mark) } },
                onDelete: { workspace.change(tab.id) { try $0.removeSelection() } },
                onEditText: { point, mark, anchor in
                    workspace.editLabel(in: tab.id, at: point, existing: mark, screenAnchor: anchor)
                },
                labelRequest: workspace.labelRequest
            )
            EditorScrollView(canvas: canvas, viewport: geometry.size, displayScale: displayScale) { zoom in
                workspace.change(tab.id) { $0.zoom = zoom }
            }
            .id(tab.id)
        }
    }

    private var delayMenu: some View {
        Menu {
            Picker("Delay", selection: $workspace.options.delay) {
                ForEach(CaptureOptions.delayPresets, id: \.self) { seconds in
                    Text(seconds == 0 ? "No delay" : "\(seconds) s").tag(seconds)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Reset delay after capture", isOn: $workspace.options.resetDelay)
        } label: {
            Text("Delay \(workspace.options.delay)s").monospacedDigit()
        }
        .frame(width: 92)
        .help("Wait before taking a screenshot. Pick Color always starts immediately.")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let tab = workspace.active {
                Text("\(tab.rendered.width) × \(tab.rendered.height) px").monospacedDigit().fixedSize()
                Divider().frame(height: 14)
            }
            let editingLabel = workspace.active?.selection?.tool == .text
            let message = workspace.labelRequest != nil
                ? "Drag the window by its title bar or move the label directly."
                : workspace.notice ?? (editingLabel
                ? "Drag to move. Double-click or press Return to edit. Delete removes the label."
                : workspace.active?.tool.hint ?? "Ready")
            Text(message)
                .foregroundStyle(.secondary).lineLimit(1)
                .help(message)
            Spacer(minLength: 0)
            Button { workspace.showSettings?() } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .labelStyle(.titleAndIcon).fixedSize()
            .help("Set clipboard behavior, shortcuts and fixed region size (⌘,)")
            delayMenu
            Toggle("Pointer", isOn: $workspace.options.includePointer)
                .toggleStyle(.switch).controlSize(.mini).fixedSize()
                .accessibilityLabel("Include mouse pointer in screenshots")
                .help("Include the mouse pointer in screenshots")
            if let tab = workspace.active {
                Divider().frame(height: 14)
                Menu {
                    Button("Fit to Window") { workspace.change { $0.zoom = nil } }
                    ForEach([25, 50, 75, 100, 150, 200, 400], id: \.self) { level in
                        Button("\(level)%") { workspace.change { $0.zoom = CGFloat(level) / 100 } }
                    }
                } label: {
                    Text(tab.zoom.map { "\(Int(($0 * 100).rounded()))%" } ?? "Fit")
                }.frame(width: 82).help("Pinch or use the scroll wheel to zoom. Scroll with two fingers to pan.")
            }
        }
        .controlSize(.small).font(.system(size: 12))
        .padding(.horizontal, 14).frame(height: 35)
    }
}
