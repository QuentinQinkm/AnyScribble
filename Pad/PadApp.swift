import SwiftUI

@main struct PadApp: App {
    @State private var pad = Pad()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            Group {
                if #available(iOS 27, *) {
                    Studio(pad: pad).toolbarVisibility(pad.mirroring ? .hidden : .automatic, for: .statusBar)
                } else {
                    Studio(pad: pad).statusBarHidden(pad.mirroring)
                }
            }
                .preferredColorScheme(.dark)
                .onAppear { pad.resume() }
                .onChange(of: phase) { _, next in
                    if next == .background { pad.recorder.stop(); pad.disconnect() }
                    if next == .active { pad.resume() }
                }
        }
    }
}

struct Studio: View {
    let pad: Pad
    @State private var pairing = false
    @Environment(\.layoutDirection) private var direction
    var body: some View {
        let left: Alignment = direction == .leftToRight ? .leading : .trailing
        CanvasView(pad: pad)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(direction == .leftToRight ? .leading : .trailing, pad.live ? 0 : 90)
            .ignoresSafeArea(.container)
            .background(Color(white: 0.045))
            .persistentSystemOverlays(pad.mirroring ? .hidden : .automatic)
            .overlay {
                if pad.recorder.phase == .recording {
                    RecordingGlow().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay(alignment: left) {
                ViewThatFits(in: .vertical) {
                    ControlRail(pad: pad, pairing: $pairing).fixedSize()
                    ScrollView { ControlRail(pad: pad, pairing: $pairing) }
                        .scrollIndicators(.hidden).frame(width: 64)
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }
            .overlay(alignment: direction == .leftToRight ? .topLeading : .topTrailing) {
                SessionStatus(pad: pad).padding(.horizontal, 92).padding(.top, 14)
            }
            .sheet(isPresented: $pairing) { PairSheet(pad: pad) }
    }
}

private struct ControlRail: View {
    let pad: Pad
    @Binding var pairing: Bool
    var body: some View {
        VStack(spacing: 3) {
            ConnectionControl(pad: pad, pairing: $pairing)
            #if targetEnvironment(simulator)
            if CommandLine.arguments.contains("--paired-test") && !pad.live {
                RailAction("Send Test Frame", "display") { pad.display(Practice.image) }
            }
            #endif
            RailDivider()
            RailAction("Pointer", "cursorarrow", selected: !pad.lecture) {
                if pad.lecture { pad.toggleLecture() }
            }.accessibilityValue(pad.lecture ? "Off" : "On")
            RailAction("Lecture", "pencil.and.scribble", selected: pad.lecture) {
                if !pad.lecture { pad.toggleLecture() }
            }.accessibilityValue(pad.lecture ? "On" : "Off")
            RailDivider()
            RecordAction(pad: pad)
            if pad.draft.sending {
                ProgressView().accessibilityLabel("Sending").frame(width: 52, height: 54)
            } else if pad.draft.destination != nil && (pad.recorder.phase == .recording || pad.draft.ready) {
                let sendLabel = pad.draft.retryMessage == nil ? "Send All" : "Retry"
                Button { pad.draft.sendAll(pad) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up").font(.system(size: 18, weight: .bold))
                        Text(sendLabel).font(.system(size: 11, weight: .bold)).minimumScaleFactor(0.75)
                    }.foregroundStyle(.black).frame(width: 52, height: 54)
                        .background(.mint, in: RoundedRectangle(cornerRadius: 18))
                }.accessibilityLabel(sendLabel).accessibilityHint("Send microphone audio and the marked frame to the linked Codex chat.")
                if pad.draft.ready {
                    RailAction("Keep local only", "xmark") { pad.draft.discard() }
                }
            }
            RailDivider()
            if pad.lecture {
                RailAction("Pen", "pencil.tip", selected: pad.tool == .pen) { pad.tool = .pen }
                RailAction("Arrow", "arrow.up.right", selected: pad.tool == .arrow) { pad.tool = .arrow }
                RailAction("Highlight", "highlighter", selected: pad.tool == .marker) { pad.tool = .marker }
                StrokeSize(pad: pad)
                RailAction("Eraser", "eraser", selected: pad.tool == .eraser) { pad.tool = .eraser }
                RailAction("Undo", "arrow.uturn.backward") { pad.surface?.edit(.undo) }.disabled(!pad.desktopInk && !pad.canUndo)
                RailAction("Clear", "trash") { pad.surface?.edit(.clear) }.disabled(!pad.desktopInk && pad.count == 0)
                RailDivider()
            }
            RailAction("Focus", "arrow.up.left.and.arrow.down.right") { pad.surface?.focus(true) }
            RailAction("Fit", "arrow.down.right.and.arrow.up.left") { pad.surface?.focus(false) }
            if !pad.recorder.latest.isEmpty && pad.recorder.phase == .idle {
                ShareLink(items: pad.recorder.latest) {
                    RailIcon(symbol: "square.and.arrow.up")
                }.accessibilityLabel("Share latest take")
            }
        }
        .font(.system(size: 20, weight: .medium)).buttonStyle(.plain).tint(.white)
        .padding(6).background {
            let outline = RoundedRectangle(cornerRadius: 32, style: .continuous)
            if #available(iOS 26, *) {
                outline.fill(.clear).glassEffect(.regular.tint(.black.opacity(0.56)), in: outline)
            } else {
                outline.fill(.ultraThickMaterial)
            }
        }.shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
}

private struct StrokeSize: View {
    let pad: Pad
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            VStack(spacing: 5) {
                Capsule().frame(width: 25, height: pad.thickness)
                Text("\(Int(pad.thickness)) pt").font(.caption2.weight(.medium))
            }.frame(width: 52, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Stroke size")
        .accessibilityValue("\(Int(pad.thickness)) pt")
        .popover(isPresented: $open, arrowEdge: .leading) {
            HStack(spacing: 6) {
                ForEach(Pad.widths, id: \.self) { width in
                    let chosen = pad.thickness == width
                    Button {
                        pad.thickness = width
                        open = false
                    } label: {
                        VStack(spacing: 4) {
                            Capsule().frame(width: 30, height: width).frame(height: 14)
                            Text("\(Int(width)) pt").font(.caption.weight(.medium))
                        }
                        .frame(width: 54, height: 56)
                        .foregroundStyle(chosen ? Color.black : .white)
                        .background(chosen ? Color.mint : .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 15))
                    }
                    .accessibilityLabel("\(Int(width)) pt")
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .buttonStyle(.plain).padding(10)
            .presentationCompactAdaptation(.popover)
            .presentationBackground(Color(white: 0.115))
        }
    }
}

private struct RailDivider: View {
    var body: some View { Rectangle().fill(.white.opacity(0.2)).frame(width: 30, height: 1).padding(.vertical, 3) }
}

private struct RailIcon: View {
    var symbol: String
    var selected = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(selected ? Color.black : .white)
            .frame(width: 43, height: 43)
            .background(selected ? Color.mint : .clear, in: Circle())
            .opacity(enabled ? 1 : 0.38)
            .frame(width: 52, height: 44).contentShape(Rectangle())
    }
}

private struct RailAction: View {
    let label: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    init(_ label: String, _ symbol: String, selected: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.symbol = symbol
        self.selected = selected
        self.action = action
    }
    var body: some View {
        Button(action: action) { RailIcon(symbol: symbol, selected: selected) }
            .accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
            .help(label)
    }
}

private struct ConnectionControl: View {
    let pad: Pad
    @Binding var pairing: Bool
    var body: some View {
        if pad.busy {
            RailAction("Cancel", "xmark") { pad.disconnect() }
        } else if pad.paired {
            Menu {
                Button("Disconnect", role: .destructive) { pad.disconnect() }
            } label: {
                RailIcon(symbol: "display").overlay(alignment: .topTrailing) {
                    Circle().fill(.mint).frame(width: 7, height: 7).padding(7)
                }
            }.accessibilityLabel(pad.live ? "Live" : "Connected")
        } else if pad.remembered {
            RailAction("Connect Mac", "display") { pad.reconnect() }
                .contextMenu { Button("Forget Mac", role: .destructive) { pad.forget() } }
        } else {
            RailAction("Pair Mac", "display") { pairing = true }.disabled(pad.recorder.phase != .idle)
        }
    }
}

private struct RecordAction: View {
    let pad: Pad
    var body: some View {
        let recorder = pad.recorder
        switch recorder.phase {
        case .idle, .recording:
            let active = recorder.phase == .recording
            Button {
                if active { pad.draft.finish(pad) } else { recorder.record(pad) }
            } label: {
                Circle().strokeBorder(.white, lineWidth: 2.5)
                    .frame(width: 44, height: 44)
                    .overlay {
                        RoundedRectangle(cornerRadius: active ? 5 : 17, style: .continuous)
                            .fill(.red).frame(width: active ? 21 : 33, height: active ? 21 : 33)
                    }.frame(width: 52, height: 54).contentShape(Rectangle())
            }.accessibilityLabel(active ? "Stop" : "Record")
                .disabled(!active && (pad.draft.id != nil || pad.draft.switching))
        case .starting, .permission:
            RailAction("Cancel", "xmark") { recorder.stop() }
        case .saving: ProgressView().accessibilityLabel("Saving").frame(width: 52, height: 54)
        }
    }
}

private struct DestinationPicker: View {
    let draft: AgentDraft
    let idle: Bool
    @State private var presented = false

    var body: some View {
        let active = draft.directory?.selected
        let locked = !idle || draft.id != nil || draft.switching
        Button { presented = true } label: {
            HStack(spacing: 8) {
                Image(systemName: active == nil ? "tray" : "bubble.left.fill").foregroundStyle(.mint)
                if draft.switching {
                    Text("Switching…")
                } else if let active {
                    Text(active.provider).foregroundStyle(.secondary)
                    Text(active.title).lineLimit(1).truncationMode(.middle)
                } else {
                    Text("Save only")
                }
                Image(systemName: locked ? "lock.fill" : "chevron.down")
                    .font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 15).frame(minHeight: 44)
            .background(.black.opacity(0.80), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.18)) }
        }
        .buttonStyle(.plain).disabled(locked)
        .accessibilityLabel("Chat destination")
        .accessibilityValue(active?.title ?? "Save only")
        .frame(maxWidth: 360, alignment: .leading)
        .popover(isPresented: $presented, arrowEdge: .top) {
            SessionList(draft: draft, presented: $presented)
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Color(white: 0.115))
                .preferredColorScheme(.dark)
        }
    }
}

private struct SessionList: View {
    let draft: AgentDraft
    @Binding var presented: Bool

    private func choose(_ key: String?) {
        presented = false
        draft.chooseSession(key)
    }

    var body: some View {
        let directory = draft.directory ?? SessionDirectory()
        VStack(spacing: 0) {
            HStack {
                Text("Recent chats").font(.headline)
                Spacer()
                if directory.refreshing { ProgressView().controlSize(.small) }
                Button { draft.refreshSessions() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.disabled(directory.refreshing).accessibilityLabel("Refresh chats")
            }.padding(.leading, 18).padding(.trailing, 6).padding(.top, 6)
            if let issue = directory.issue {
                Text(issue).font(.caption).foregroundStyle(.orange).padding(.horizontal)
            } else if directory.choices.isEmpty && !directory.refreshing {
                Text("No recent chats. Link a chat on the Mac.").font(.callout).padding()
            }
            List {
                ForEach(directory.choices) { session in
                    Button { choose(session.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.title).font(.body.weight(.medium)).lineLimit(2)
                                Text([session.provider, session.project, session.shortID]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            if session.id == directory.selected?.id {
                                Image(systemName: "checkmark").foregroundStyle(.mint)
                            }
                        }.contentShape(Rectangle())
                    }.accessibilityLabel(session.title)
                        .accessibilityValue(session.project + " " + session.shortID)
                        .accessibilityAddTraits(session.id == directory.selected?.id ? .isSelected : [])
                }
            }.listStyle(.plain)
            Divider()
            Button { choose(nil) } label: {
                HStack {
                    Label("Save only", systemImage: "tray")
                    Spacer()
                    if directory.selected == nil { Image(systemName: "checkmark").foregroundStyle(.mint) }
                }.padding().contentShape(Rectangle())
            }
        }.buttonStyle(.plain).frame(width: 360, height: 430)
            .onAppear { draft.refreshSessions() }
    }
}

private struct SessionStatus: View {
    let pad: Pad
    @Environment(\.openURL) private var openURL
    var body: some View {
        let recorder = pad.recorder
        VStack(alignment: .leading, spacing: 8) {
            if pad.draft.directory != nil {
                DestinationPicker(draft: pad.draft, idle: recorder.phase == .idle)
            }
            if !pad.mirroring || recorder.phase != .idle || pad.draft.ready || pad.draft.sending || !pad.lecture {
                HStack(spacing: 9) {
                    if pad.draft.sending {
                        Text(pad.desktopInk ? "Sending from Mac…" : "Sending audio and frame…")
                    } else if pad.draft.ready {
                        Text(pad.draft.retryMessage ?? (pad.desktopInk ? "Recording saved on Mac" : "Audio and frame ready"))
                    } else if recorder.phase == .recording {
                        Image(systemName: "mic.fill").foregroundStyle(.red)
                        if pad.desktopInk { Text("Mac") }
                        Text(recorder.since, style: .timer).monospacedDigit().fixedSize()
                    } else if recorder.phase == .saving {
                        Text("Saving…")
                    } else if !pad.mirroring {
                        Text(pad.status)
                        Text(pad.zoom, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    if pad.draft.directory == nil, let chat = pad.draft.destination, recorder.phase == .recording || pad.draft.ready { Text("Codex · \(chat)") }
                    if !pad.lecture { Text(pad.mouseEnabled ? "Pencil clicks on" : "Local pointer") }
                }
                .padding(.horizontal, 14).frame(minHeight: 34).background(.black.opacity(0.78), in: Capsule())
                .allowsHitTesting(false)
            }
            if recorder.phase == .idle && !pad.draft.ready && !pad.draft.sending,
               let message = pad.error ?? recorder.message ?? (pad.paired && !pad.live ? "Choose Mirror on your Mac to share the display." : nil) {
                HStack {
                    Text(message)
                    if recorder.denied {
                        Button("Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    }
                }.padding(12).background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 16))
                    .task(id: recorder.message) {
                        guard recorder.message != nil, !recorder.denied else { return }
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { recorder.message = nil }
                    }
            }
        }.foregroundStyle(.white).font(.subheadline.weight(.medium))
    }
}

// Avoid full-screen angular shading here. It was rasterized on the main
// thread during hit testing and timer updates, stalling the start of a stroke.
private struct RecordingGlow: View {
    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            edge.strokeBorder(.red.opacity(0.09), lineWidth: 10)
            edge.strokeBorder(.red.opacity(0.22), lineWidth: 5)
            edge.strokeBorder(.red, lineWidth: 2)
        }
    }
}

struct PairSheet: View {
    @Bindable var pad: Pad
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Pair your Mac").font(.title.bold())
            Text("Open AnyScribbleMac and choose Pair iPad. Enter the code here, then start sharing on the Mac.")
            TextField("One-time code", text: $pad.code)
                .font(.system(.title3, design: .monospaced))
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .textInputAutocapitalization(.characters).disabled(pad.busy)
            if let error = pad.error { Text(error).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { pad.disconnect(); dismiss() }
                Spacer()
                Button(pad.busy ? "Connecting…" : "Connect") { pad.connect() }
                    .buttonStyle(.borderedProminent).disabled(pad.busy || pad.cleanCode.count != 20)
            }.controlSize(.large)
        }.padding(32)
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(pad.busy)
        .onChange(of: pad.paired) { _, paired in if paired { dismiss() } }
    }
}
