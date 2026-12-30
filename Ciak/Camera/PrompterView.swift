import SwiftUI

/// Il copione sopra l'inquadratura. È solo sullo schermo: nel video non compare.
/// Sta in alto, vicino all'obiettivo frontale, così lo sguardo resta in camera.
struct PrompterView: View {
    let script: String
    let settings: PrompterSettings
    let isRecording: Bool

    @State private var index = 0
    @State private var clock = PrompterClock()
    @State private var textHeight: CGFloat = 0
    @State private var dragStart: TimeInterval?

    private var lines: [String] { Script.lines(script) }
    private var duration: TimeInterval { max(Script.seconds(script, wordsPerMinute: settings.wordsPerMinute), 1) }

    var body: some View {
        Group {
            switch settings.mode {
            case .lines: lineByLine
            case .scroll: scrolling
            }
        }
        .frame(maxWidth: 620)
        .background(Color.black.opacity(settings.background))
        .onChange(of: isRecording) { _, recording in
            // A battute si resta dove si è: così si può girare un ciak per battuta.
            guard settings.mode == .scroll else { return }
            if recording { clock.restart(at: Date()) } else { clock.pause(at: Date()) }
        }
        .onChange(of: script) { _, _ in index = 0 }
    }

    // MARK: Battute

    private var lineByLine: some View {
        let position = min(index, max(lines.count - 1, 0))
        return VStack(spacing: 0) {
            Button { index = min(position + 1, max(lines.count - 1, 0)) } label: {
                VStack(spacing: 10) {
                    text(lines.isEmpty ? "" : lines[position])
                    if position + 1 < lines.count {
                        Text(lines[position + 1])
                            .font(.system(size: settings.fontSize * 0.55, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6 * settings.textOpacity))
                            .shadow(color: .black, radius: 2)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .contentShape(Rectangle())
            }
            .accessibilityHint("Tocca per la battuta successiva")

            HStack(spacing: 0) {
                control("backward.end.fill", "Da capo") { index = 0 }.disabled(position == 0)
                control("chevron.left", "Battuta precedente") { index = max(position - 1, 0) }.disabled(position == 0)
                Spacer()
                Text("\(position + 1) di \(lines.count)")
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(color: .black, radius: 2)
                Spacer()
                control("chevron.right", "Battuta successiva") { index = min(position + 1, lines.count - 1) }
                    .disabled(position + 1 >= lines.count)
                Color.clear.frame(width: 44, height: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Scorrimento

    private var scrolling: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                TimelineView(.animation(paused: !clock.isRunning)) { timeline in
                    let progress = min(clock.elapsed(at: timeline.date) / duration, 1)
                    // Comincia con la prima riga già visibile e finisce con l'ultima ancora sullo schermo.
                    let travel = max(textHeight - settings.fontSize * 1.4, 0)
                    text(script)
                        .fixedSize(horizontal: false, vertical: true)
                        .background {
                            GeometryReader { inner in
                                Color.clear.preference(key: HeightKey.self, value: inner.size.height)
                            }
                        }
                        .frame(width: geo.size.width - 28)
                        .offset(x: 14, y: 12 - travel * progress)
                }
            }
            .frame(height: settings.fontSize * 5.2)
            .clipped()
            .contentShape(Rectangle())
            .onPreferenceChange(HeightKey.self) { textHeight = $0 }
            .onTapGesture { toggle() }
            .gesture(DragGesture(minimumDistance: 8).onChanged(drag).onEnded { _ in dragStart = nil })

            HStack(spacing: 0) {
                control("backward.end.fill", "Da capo") { clock.seek(to: 0, at: Date()) }
                Spacer()
                control(clock.isRunning ? "pause.fill" : "play.fill", clock.isRunning ? "Ferma" : "Scorri") { toggle() }
                Spacer()
                Color.clear.frame(width: 44, height: 1)
            }
            .buttonStyle(.plain)
        }
    }

    private func toggle() {
        let now = Date()
        if clock.isRunning { clock.pause(at: now) } else { clock.start(at: now) }
    }

    private func drag(_ value: DragGesture.Value) {
        let now = Date()
        let start = dragStart ?? min(clock.elapsed(at: now), duration)
        dragStart = start
        let perPoint = duration / Double(max(textHeight, 1))
        clock.seek(to: min(max(start - Double(value.translation.height) * perPoint, 0), duration), at: now)
    }

    // MARK: Pezzi comuni

    private func text(_ string: String) -> some View {
        Text(string)
            .font(.system(size: settings.fontSize, weight: .semibold))
            .foregroundStyle(.white.opacity(settings.textOpacity))
            // Con il fondo trasparente il testo deve leggersi anche su un'immagine chiara.
            .shadow(color: .black, radius: 3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .shadow(color: .black, radius: 2)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PrompterSheet: View {
    let target: RecordingTarget
    @Binding var settings: PrompterSettings
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editingScript = false

    private var script: String { store.sketch(target)?.script ?? "" }

    var body: some View {
        NavigationStack {
            InkForm {
                Section {
                    Toggle("Copione sullo schermo", isOn: $settings.isOn)
                    Button(script.isEmpty ? "Scrivi o importa il copione" : "Modifica il copione") { editingScript = true }
                } footer: {
                    Text("Lo vedi solo tu: nel video registrato non compare.")
                }
                if settings.isOn {
                    Section {
                        Picker("Come", selection: $settings.mode) {
                            ForEach(PrompterSettings.Mode.allCases) { Text($0.label).tag($0) }
                        }
                        if settings.mode == .scroll {
                            slider("Velocità", $settings.wordsPerMinute, 60...220, "\(Int(settings.wordsPerMinute)) parole al minuto")
                        }
                    } footer: {
                        Text(settings.mode == .lines
                             ? "Ogni riga del copione è una battuta. Tocca il testo per passare alla successiva."
                             : "Parte quando inizi a registrare. Tocca per fermarlo, trascina per spostarti.")
                    }
                    Section {
                        slider("Grandezza", $settings.fontSize, 18...48, "\(Int(settings.fontSize))")
                        slider("Testo", $settings.textOpacity, 0.3...1, "\(Int(settings.textOpacity * 100))%")
                        slider("Fondo", $settings.background, 0...1, "\(Int(settings.background * 100))%")
                        Button("Effetto filigrana") {
                            settings.background = 0
                            settings.textOpacity = 0.55
                        }
                    } header: {
                        Text("Aspetto")
                    }
                }
            }
            .navigationTitle("Copione")
            .navigationBarTitleDisplayMode(.inline)
            .darkNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
            .sheet(isPresented: $editingScript) { ScriptSheet(target: target, text: script) }
        }
        .tint(Ink.accent)
        .onChange(of: settings) { _, new in new.save() }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(label).foregroundStyle(Ink.dim)
            }
            Slider(value: value, in: range).accessibilityLabel(title)
        }
    }
}
