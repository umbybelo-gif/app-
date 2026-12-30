import SwiftUI

struct DeviceCalendarView: View {
    @Environment(DeviceCalendar.self) private var device
    @State private var message: String?

    var body: some View {
        InkForm {
            Section {
                Toggle("Leggi i miei impegni", isOn: Binding(get: { device.isActive }, set: { on in
                    if on { connect() } else { device.disable() }
                }))
            } footer: {
                Text("Compaiono in agenda e contano come occupati quando cerchi un orario libero. Ciak li legge soltanto: non li modifica, non li salva e non li invia.")
            }
            if device.isActive {
                Section {
                    Toggle("Nascondi i titoli", isOn: Binding(get: { device.hidesTitles }, set: { device.setHidesTitles($0) }))
                } footer: {
                    Text("Mostra solo “Impegno”, utile se apri l'agenda davanti a un cliente.")
                }
                Section {
                    ForEach(device.sources) { source in
                        Toggle(isOn: Binding(get: { !device.excluded.contains(source.id) },
                                             set: { device.setIncluded(source.id, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title)
                                if !source.account.isEmpty {
                                    Text(source.account).font(.system(size: 14)).foregroundStyle(Ink.dim)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Calendari")
                } footer: {
                    Text("Compleanni, festività e impegni segnati “Libero” si vedono ma non occupano tempo.")
                }
            }
        }
        .navigationTitle("Calendario dell'iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .darkNavigationBar()
        .messageAlert("Ciak", message: $message)
    }

    private func connect() {
        Task {
            do { try await device.enable() } catch { message = error.localizedDescription }
        }
    }
}
