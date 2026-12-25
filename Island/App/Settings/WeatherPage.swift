import SwiftUI

/// Settings → Weather: the contact MET Norway asks for, the city, found by name, and the unit.
struct WeatherPage: View {
    static let terms = URL(string: "https://api.met.no/doc/TermsOfService")!

    let store: WeatherStore
    let search: PlaceSearching
    @State private var contact = ""
    @State private var acceptsTerms = false
    @State private var contactProblem: String?
    @State private var query = ""
    @State private var results: [WeatherPlace] = []
    @State private var note: String?
    @State private var isSearching = false

    var body: some View {
        Group {
            SettingsCard {
                if let saved = store.contact {
                    SettingsRow(title: "Your contact for MET Norway", detail: saved) {
                        Button("Remove") { store.setContact(nil) }
                            .accessibilityLabel("Remove your contact and stop asking for forecasts")
                    }
                } else {
                    SettingsNote("MET Norway, where the forecasts come from, asks everyone using its service for an email or website it can reach them at, and to accept its terms. Charm Notch sends what you give here with each request, and asks for nothing until you do.")
                    SettingsRow(title: "Your email or website") {
                        TextField("you@example.com", text: $contact)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 210)
                            .onSubmit(saveContact)
                    }
                    SettingsRow(title: "MET Norway's terms") {
                        Toggle("I accept them", isOn: $acceptsTerms)
                    }
                    if let contactProblem {
                        SettingsNote(contactProblem)
                    }
                    SettingsRow(title: "") {
                        HStack(spacing: 12) {
                            Link("Read the terms", destination: Self.terms)
                            Button("Turn On Forecasts", action: saveContact)
                                .disabled(!acceptsTerms || contact.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
            SettingsCard {
                SettingsRow(title: "City", detail: store.place.map { [$0.name, $0.region].filter { !$0.isEmpty }.joined(separator: ", ") } ?? "None chosen yet") {
                    HStack(spacing: 6) {
                        TextField("Search for a city", text: $query)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onSubmit(runSearch)
                        Button("Search", action: runSearch)
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                    }
                }
                ForEach(results) { place in
                    SettingsRow(title: place.name, detail: place.region.isEmpty ? nil : place.region) {
                        Button("Choose") {
                            store.setPlace(place)
                            results = []
                            query = ""
                        }
                        .accessibilityLabel("Choose \(place.name)")
                    }
                }
                if let note {
                    SettingsNote(note)
                }
                SettingsRow(title: "Units") {
                    Picker("Units", selection: Binding(get: { store.unit }, set: { store.unit = $0 })) {
                        ForEach(TemperatureUnit.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text("Forecasts are from MET Norway, under CC BY 4.0. To get one, Charm Notch sends your contact and the city's position, rounded to about a kilometre, to api.met.no, which also sees this Mac's IP address. Searching sends the name you type to Apple. Your own location is never used.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func saveContact() {
        guard acceptsTerms else { return }
        if store.setContact(contact) {
            contact = ""
            acceptsTerms = false
            contactProblem = nil
        } else {
            contactProblem = "That doesn't look like an email or web address."
        }
    }

    private func runSearch() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !isSearching else { return }
        isSearching = true
        note = nil
        Task {
            defer { isSearching = false }
            do {
                results = try await search.search(text)
                note = results.isEmpty ? "No place found by that name." : nil
            } catch {
                results = []
                note = "The search didn't work: \(error.localizedDescription)"
            }
        }
    }
}
