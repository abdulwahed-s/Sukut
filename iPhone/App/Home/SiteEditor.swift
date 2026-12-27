import SwiftUI

/// Adds a website, or changes its name and address.
struct SiteEditor: View {
    @Environment(\.dismiss) private var dismiss
    let site: Site?
    @State private var address: String
    @State private var name: String
    @FocusState private var focus: Bool

    init(site: Site?) { self.site = site; _address = State(initialValue: site?.url ?? ""); _name = State(initialValue: site?.name ?? "") }

    var body: some View {
        let url = Address.url(address), missing = Sites.shared.missing, twice = url.map { Sites.shared.has($0, besides: site) } ?? false
        NavigationStack {
            Form {
                Section {
                    TextField(text: $address, prompt: Text(verbatim: "example.com")) { Text(L("Address", "العنوان")) }
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus).submitLabel(.done).onSubmit(save).accessibilityLabel(L("Address", "العنوان")).accessibilityIdentifier("site-address")
                    TextField(L("Name (optional)", "الاسم (اختياري)"), text: $name).submitLabel(.done).onSubmit(save).accessibilityLabel(L("Name (optional)", "الاسم (اختياري)")).accessibilityIdentifier("site-name")
                } footer: {
                    if !address.isEmpty, url == nil { Text(L("Enter an address such as example.com.", "أدخل عنوانًا مثل \(isolated("example.com")).")).foregroundStyle(Color.caution) }
                    if twice { Text(L("This website is already on Home.", "هذا الموقع موجود في الرئيسية.")).foregroundStyle(Color.caution) }
                }.listRowBackground(Color.card)
                if site == nil, !missing.isEmpty {
                    Section(L("Add back", "إعادة الإضافة")) {
                        ForEach(missing) { known in Button { Sites.shared.add(known); dismiss() } label: { Label(known.name, systemImage: known.symbol ?? "globe") } }
                    }.listRowBackground(Color.card)
                }
            }
            .scrollContentBackground(.hidden).background(Color.page)
            .navigationTitle(site == nil ? L("Add website", "إضافة موقع") : L("Edit website", "تعديل الموقع")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "إلغاء"), systemImage: "xmark", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("Save", "حفظ"), systemImage: "checkmark", role: .confirm, action: save).disabled(url == nil || twice) }
            }
            .onAppear { focus = site == nil }
        }.tint(.sukut).presentationDetents([.medium, .large])
    }
    private func save() {
        guard let url = Address.url(address), !Sites.shared.has(url, besides: site) else { return }
        if let site { Sites.shared.change(site, name: name, url: url) } else {
            var new = Site(name: name.trimmingCharacters(in: .whitespacesAndNewlines), url: url.absoluteString)
            if new.name.isEmpty { new.name = new.host }
            Sites.shared.add(new)
        }
        dismiss()
    }
}

/// Reorders, renames and removes websites.
struct SitesArranger: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sites = Sites.shared
    @State private var mode = EditMode.active
    @State private var editing: Site?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(sites.all) { site in
                        Button { editing = site } label: {
                            VStack(alignment: .leading, spacing: 2) { Text(site.name).foregroundStyle(Color.primary); Text(isolated(site.host)).font(.footnote).foregroundStyle(Color.detail).lineLimit(1).minimumScaleFactor(0.5) }
                        }.accessibilityLabel(Text(verbatim: site.name + L(", ", "، ") + isolated(site.host))).accessibilityHint(L("Changes the name or address", "يغيّر الاسم أو العنوان"))
                    }.onDelete { sites.remove(at: $0) }.onMove { sites.move(from: $0, to: $1) }
                } footer: { Text(L("Drag to change the order. Tap a website to rename it.", "اسحب لتغيير الترتيب. اضغط على موقع لتغيير اسمه.")) }.listRowBackground(Color.card)
            }
            .environment(\.editMode, $mode).scrollContentBackground(.hidden).background(Color.page)
            .overlay { if sites.all.isEmpty { ContentUnavailableView(L("No websites", "لا مواقع"), systemImage: "globe", description: Text(L("Add one with the plus button.", "أضف موقعًا بزر الإضافة."))) } }
            .navigationTitle(L("Edit websites", "تعديل المواقع")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(L("Add website", "إضافة موقع"), systemImage: "plus") { adding = true } }
                ToolbarItem(placement: .confirmationAction) { Button(L("Done", "تم"), systemImage: "checkmark", role: .confirm) { dismiss() } }
            }
            .sheet(isPresented: $adding) { SiteEditor(site: nil) }
            .sheet(item: $editing) { SiteEditor(site: $0) }
        }.tint(.sukut)
    }
}
