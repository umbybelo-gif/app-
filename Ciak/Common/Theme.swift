import SwiftUI

// MARK: - Colori

/// L'idea è il foglio di camera sul set: fondo lavagna, righe sottili, numeri grandi e pezzi di nastro.
/// Il colore ha sempre un significato: ogni cliente ha il suo nella propria scheda, ogni tipo di impegno
/// ha il suo in agenda. Il rosso è sempre registrazione o ritardo. Niente sfumature, aloni o ombre.
enum Ink {
    static let bg = Color(hex: "1C2321")
    static let surface = Color(hex: "26302C")
    static let surfaceHigh = Color(hex: "324039")
    static let stroke = Color(hex: "3C4843")
    static let strokeStrong = Color(hex: "6B7A73")

    static let text = Color(hex: "EEF0EA")
    static let dim = Color(hex: "A9B3AD")
    static let faint = Color(hex: "8D9992")
    /// Testo sopra un colore pieno.
    static let onTape = Color(hex: "161B19")

    /// Le azioni sono in gesso: il colore resta ai clienti.
    static let accent = text
    static let gold = Color(hex: "EFD24A")
    static let live = Color(hex: "EE6A50")
    static let good = Color(hex: "9CCB9F")
    static let sent = Color(hex: "A9B8E8")
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: 1)
    }

    static func project(_ index: Int) -> Color { Color(hex: ProjectPalette.hex(index)) }
}

extension AgendaCategory {
    var color: Color {
        switch self {
        case .shoot: return Ink.live
        case .editing: return Color(hex: "BBA0EA")
        case .release: return Ink.gold
        case .call: return Color(hex: "7CC4E8")
        case .meeting: return Ink.good
        case .delivery: return Color(hex: "F0A868")
        case .personal: return Color(hex: "B9C1BC")
        case .external: return Color(hex: "C99F7F")
        }
    }
}

extension SketchStatus {
    var tint: Color {
        switch self {
        case .toShoot: return Ink.gold
        case .shot: return Ink.text
        case .sent, .editing: return Ink.sent
        case .delivered, .published: return Ink.good
        }
    }
}

extension PackageStatus {
    var tint: Color {
        switch self {
        case .paid: return Ink.good
        case .partial, .unpaid: return Ink.gold
        case .overdue: return Ink.live
        }
    }
}

// MARK: - Caratteri

extension View {
    /// Titoli stretti e alti, come i crediti in fondo a una locandina.
    func displayFont(_ size: CGFloat, weight: Font.Weight = .bold) -> some View {
        self.font(.system(size: size * 1.2, weight: weight))
            .fontWidth(.compressed)
    }

    /// Didascalie: testo normale, solo più piccolo.
    func techFont(_ size: CGFloat = 10, weight: Font.Weight = .medium) -> some View {
        self.font(.system(size: size + 3, weight: weight))
    }
}

// MARK: - Superfici

extension View {
    /// Un piano appena più chiaro del fondo, senza bordi né angoli tondi.
    func card(radius: CGFloat = 0, fill: Color = Ink.surface) -> some View {
        self.background(fill)
    }

    func screen() -> some View {
        self.background(Ink.bg.ignoresSafeArea())
    }

    /// Fascia di colore a tutta larghezza dentro una pagina con margini di 20 punti.
    func band(_ color: Color) -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 18)
            .foregroundStyle(Ink.onTape)
            .background(color)
            .padding(.horizontal, -20)
    }

    func darkNavigationBar() -> some View {
        self.toolbarBackground(Ink.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }

    /// La barra prende il colore della fascia che ha sotto.
    func bandNavigationBar(_ color: Color) -> some View {
        self.toolbarBackground(color, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
    }

    func darkForm() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Ink.bg.ignoresSafeArea())
    }
}

/// Modulo con le righe nei colori dell'app invece del grigio di sistema.
struct InkForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form {
            Group { content() }.listRowBackground(Ink.surface)
        }
        // Gli interruttori accesi in gesso non si distinguerebbero dal pomello.
        .toggleStyle(SwitchToggleStyle(tint: Ink.good))
        .darkForm()
    }
}

/// Riga sottile a tutta larghezza.
struct Rule: View {
    var body: some View { Rectangle().fill(Ink.stroke).frame(height: 1) }
}

// MARK: - Componenti

/// Un pezzo di nastro con una scritta. Senza colore è semplice testo.
struct TechChip: View {
    let text: String
    var icon: String?
    var tint: Color = Ink.dim

    private var isPlain: Bool { tint == Ink.dim || tint == Ink.faint }

    var body: some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)) }
            Text(text).font(.system(size: 13, weight: isPlain ? .regular : .semibold)).lineLimit(1)
        }
        .fixedSize()
        .foregroundStyle(isPlain ? tint : Ink.onTape)
        .padding(.horizontal, isPlain ? 0 : 7)
        .padding(.vertical, isPlain ? 0 : 3)
        .background(isPlain ? Color.clear : tint)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(Ink.text)
                Spacer()
                if let trailing { Text(trailing).font(.system(size: 14)).foregroundStyle(Ink.dim) }
            }
            Rule()
        }
        .padding(.top, 10)
    }
}

/// Azione principale: un blocco pieno.
struct AccentButtonStyle: ButtonStyle {
    var tint: Color = Ink.text

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Ink.onTape)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(tint)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Azione secondaria: solo contorno.
struct OutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(Ink.text)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .overlay(Rectangle().strokeBorder(Ink.strokeStrong, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Azione rapida dentro una riga.
struct SmallButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Ink.text)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .overlay(Rectangle().strokeBorder(Ink.strokeStrong, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct GlyphButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Ink.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Le strisce diagonali della tavoletta del ciak.
struct SlateStripes: Shape {
    var stripe: CGFloat = 44

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        let slant = rect.height * 0.6
        var x = rect.minX - slant
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + slant, y: rect.minY))
            path.addLine(to: CGPoint(x: x + slant + stripe, y: rect.minY))
            path.addLine(to: CGPoint(x: x + stripe, y: rect.maxY))
            path.closeSubpath()
            x += stripe * 2
        }
        return path
    }
}

struct SlateBand: View {
    var height: CGFloat = 64

    var body: some View {
        SlateStripes().fill(Ink.text).frame(height: height).background(Ink.surfaceHigh).clipped()
            .accessibilityHidden(true)
    }
}

struct ProgressOverlay: View {
    let text: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().tint(Ink.text)
                Text(text).font(.system(size: 15)).foregroundStyle(Ink.text)
            }
            .padding(28)
            .background(Ink.surfaceHigh)
        }
    }
}
