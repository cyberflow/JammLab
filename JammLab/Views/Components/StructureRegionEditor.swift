import SwiftUI

/// Existing region Edit presentation; musical edits are committed atomically by the ViewModel.
struct StructureRegionEditor: View {
    let session: StructureRegionEditSession
    let onSave: (MusicStructureEditing.Properties, Bool, MusicStructureEditing.Operation) throws -> Void
    let onCancel: () -> Void
    @State private var name: String
    @State private var function: SectionFunction
    @State private var group: MusicStructureEditing.Group
    @State private var includeInStructure: Bool
    @State private var error: String?
    @Environment(\.appColors) private var appColors

    init(session: StructureRegionEditSession,
         onSave: @escaping (MusicStructureEditing.Properties, Bool, MusicStructureEditing.Operation) throws -> Void,
         onCancel: @escaping () -> Void) {
        self.session = session
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: session.section.map { $0.customName ?? "" } ?? session.note.title)
        _function = State(initialValue: session.section?.function ?? .unknown)
        _group = State(initialValue: session.section?.structuralGroupID.map(MusicStructureEditing.Group.existing) ?? .none)
        _includeInStructure = State(initialValue: session.section != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.panelPadding) {
            AppSectionTitle(title: session.section == nil ? "Edit Region" : "Edit Music Section")
            TextField("Name (blank uses function)", text: $name)
                .textFieldStyle(.roundedBorder)
                .help("Set a custom name. For musical sections, an empty name displays the selected function.")
                .accessibilityLabel("Region name")
            if session.section == nil {
                Toggle("Include in Music Structure", isOn: $includeInStructure)
                    .help("Turn this region into a manual musical section. It must not overlap another musical section.")
                    .accessibilityLabel("Include region in music structure")
            }
            if includeInStructure {
                Picker("Function", selection: $function) {
                    ForEach(session.availableFunctions, id: \.rawValue) { value in
                        Text(value.displayName).tag(value)
                    }
                }
                .help("Set the musical role independently of its structural group and custom name.")
                .accessibilityLabel("Section function")
                Picker("Group", selection: $group) {
                    Text("None").tag(MusicStructureEditing.Group.none)
                    ForEach(session.groups) { item in
                        Text(item.label).tag(MusicStructureEditing.Group.existing(item.id))
                    }
                    Text("New group (" + MusicStructureEditing.nextGroupLabel(in: session.groups) + ")")
                        .tag(MusicStructureEditing.Group.new)
                }
                .help("Assign the same group to related musical material, or create a new group. Function does not determine group membership.")
                .accessibilityLabel("Structural group")
                if session.section != nil {
                    Divider()
                    Text("Split position: " + TimeFormatter.mmssTenths(session.splitTime))
                        .font(AppTheme.Typography.captionMonospaced)
                        .foregroundStyle(appColors.secondaryText)
                    Button("Save and Split at Marker") { save(.split(session.splitTime)) }
                        .disabled(!session.canSplit)
                        .help("Split at the playback marker captured when Edit opened. Both parts keep the function and name; their groups are cleared.")
                        .accessibilityLabel("Save and split music section at playback marker")
                    Button("Save and Merge with Next Section") { save(.mergeNext) }
                        .disabled(!session.canMerge)
                        .help("Merge only adjacent musical sections. Keep this section's details and discard the next section's details. The merged group is cleared.")
                        .accessibilityLabel("Save and merge with next music section")
                    Text("Merge keeps this section’s name, function, color and comment; the next section’s details are discarded. Split and merge clear group membership.")
                        .font(AppTheme.Typography.badge)
                        .foregroundStyle(appColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error {
                Text(error)
                    .font(AppTheme.Typography.badge)
                    .foregroundStyle(appColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .help("Close without applying changes.")
                    .accessibilityLabel("Cancel region editing")
                Button("Save") { save(.save) }
                    .keyboardShortcut(.defaultAction)
                    .help("Apply these changes as one undoable edit.")
                    .accessibilityLabel("Save region changes")
            }
        }
        .padding(AppTheme.Spacing.panelPadding)
        .frame(width: AppTheme.Window.structureRegionEditorWidth)
        .background(appColors.panelBackground)
    }

    private func save(_ operation: MusicStructureEditing.Operation) {
        do { try onSave(.init(name: name, function: function, group: group), includeInStructure, operation) }
        catch { self.error = error.localizedDescription }
    }
}
