import SwiftUI

struct DeviceCalendarView: View {
    @Environment(DeviceCalendar.self) private var device
    @State private var message: String?
    @State private var confirmStop = false

    var body: some View {
        InkForm {
            Section {
                Toggle("Leggi i miei impegni", isOn: Binding(get: { device.isActive }, set: { on in
                    if on { run { try await device.enable() } } else { device.disable() }
                }))
            } footer: {
                Text("Compaiono in agenda e contano come occupati quando cerchi un orario libero. Ciak li legge soltanto: non li modifica, non li salva e non li invia.")
            }
            Section {
                Toggle("Scrivi gli impegni di Ciak", isOn: Binding(get: { device.isExporting }, set: { on in
                    if on { run { try await device.startExporting() } } else { confirmStop = true }
                }))
                if device.isExporting {
                    Toggle("Anche le pubblicazioni", isOn: Binding(get: { device.exportsReleases },
                                                                   set: { device.setExportsReleases($0) }))
                }
            } footer: {
                Text(device.exportError ?? "Appuntamenti e riprese finiscono in un calendario separato chiamato “Ciak”, con nome del cliente, orario e luogo. Modificali da Ciak: i cambiamenti fatti nel Calendario vengono sovrascritti.")
            }
            .confirmationDialog("Smettere di scrivere nel Calendario?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Elimina il calendario “Ciak”", role: .destructive) { run { try device.stopExporting() } }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Si elimina il calendario “Ciak” con tutto ciò che contiene, anche eventi aggiunti a mano. In Ciak non cambia niente.")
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

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { message = error.localizedDescription }
        }
    }
}
