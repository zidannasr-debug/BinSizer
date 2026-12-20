import SwiftUI

struct Lot: Codable, Identifiable, Hashable {
    var code: String
    var farm: String
    var id: String { code }
}

/// Lots are kept on the phone and shared with the PC when it can be reached.
final class LotStore: ObservableObject {
    @Published private(set) var lots: [Lot] = []
    @Published var currentCode: String {
        didSet { UserDefaults.standard.set(currentCode, forKey: "currentLot") }
    }

    init() {
        currentCode = UserDefaults.standard.string(forKey: "currentLot") ?? ""
        if let d = UserDefaults.standard.data(forKey: "lots"), let l = try? JSONDecoder().decode([Lot].self, from: d) {
            lots = l
        }
    }

    var current: Lot? { lots.first { $0.code == currentCode } }

    private func save() {
        if let d = try? JSONEncoder().encode(lots) { UserDefaults.standard.set(d, forKey: "lots") }
    }

    func add(code: String, farm: String, host: String) {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let f = farm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        if let i = lots.firstIndex(where: { $0.code == c }) {
            lots[i].farm = f
        } else {
            lots.insert(Lot(code: c, farm: f), at: 0)
        }
        currentCode = c
        save()
        Task { await API.addLot(host: host, lot: Lot(code: c, farm: f)) }
    }

    func remove(_ lot: Lot) {
        lots.removeAll { $0.code == lot.code }
        if currentCode == lot.code { currentCode = "" }
        save()
    }

    /// Bring in lots created on the PC (or on another phone).
    func sync(host: String) async {
        guard !host.isEmpty, let remote = await API.lots(host: host) else { return }
        let merged: [Lot] = await MainActor.run {
            var merged = lots
            for r in remote where !merged.contains(where: { $0.code == r.code }) { merged.append(r) }
            lots = merged
            save()
            return merged
        }
        // lots made on this phone that the PC doesn't know yet (read from the copy, not off the main thread)
        for l in merged where !remote.contains(where: { $0.code == l.code }) {
            await API.addLot(host: host, lot: l)
        }
    }
}

struct LotPickerView: View {
    @ObservedObject var store: LotStore
    let host: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var adding = false
    @State private var newCode = ""
    @State private var newFarm = ""

    private var filtered: [Lot] {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return store.lots }
        return store.lots.filter { $0.code.localizedCaseInsensitiveContains(q) || $0.farm.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        adding = true
                    } label: {
                        Label(tr("لوت جديد", "New lot"), systemImage: "plus.circle.fill")
                            .fontWeight(.semibold)
                    }
                }
                if store.lots.isEmpty {
                    Section {
                        Text(tr("لسه مفيش لوتات. اعمل لوت جديد واكتب رقمه واسم المزرعة.",
                                "No lots yet. Add one with its number and farm name."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section(tr("اللوتات", "Lots")) {
                        ForEach(filtered) { lot in
                            Button {
                                Haptics.select()
                                store.currentCode = lot.code
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(lot.code).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                        if !lot.farm.isEmpty {
                                            Text(lot.farm).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if lot.code == store.currentCode {
                                        Image(systemName: "checkmark").foregroundStyle(brandGreen).fontWeight(.semibold)
                                    }
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.remove(lot) } label: {
                                    Label(tr("مسح", "Delete"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: Text(tr("دوّر برقم اللوت أو المزرعة", "Search lot or farm")))
            .navigationTitle(tr("اختار اللوت", "Choose lot"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("إغلاق", "Close")) { dismiss() }
                }
            }
            .task { await store.sync(host: host) }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    Form {
                        Section {
                            TextField(tr("رقم اللوت", "Lot number"), text: $newCode)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled(true)
                            TextField(tr("اسم المزرعة", "Farm name"), text: $newFarm)
                        } footer: {
                            Text(tr("كل الصناديق اللي هتصوّرها بعد كده هتتسجّل على اللوت ده لحد ما تغيّره.",
                                    "Every bin you scan from now on is saved under this lot until you change it."))
                        }
                    }
                    .navigationTitle(tr("لوت جديد", "New lot"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(tr("إلغاء", "Cancel")) { adding = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(tr("حفظ", "Save")) {
                                store.add(code: newCode, farm: newFarm, host: host)
                                Haptics.success()
                                newCode = ""; newFarm = ""
                                adding = false
                                dismiss()
                            }
                            .fontWeight(.semibold)
                            .disabled(newCode.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }
}
