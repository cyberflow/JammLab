# Phase 7 — Manual music structure editing

## Delivered behavior

All five requested operations use existing regions and their **Edit** action:

1. Change functional classification independently of the displayed custom name.
2. Assign an existing structural group, clear membership, or create a new group.
3. Turn an ordinary region into a manual music section, including without prior analysis.
4. Split a section at the playback marker captured when Edit opens.
5. Merge a section with its next adjacent musical section.

No new timeline track, ML inference provider, automatic regrouping, A-prime
classification, or unrelated playback behavior is introduced. Grouping quality
remains deferred under [MS-001](technical-debt.md).

## Editing rules

The existing region context menu opens a dedicated form for regions; markers and
tempo markers retain their previous editors. The form owns a temporary draft.
Cancel changes nothing. Save applies the complete candidate as one Undo action;
errors remain inside the form and do not partially change the project.

- **Function:** all existing domain functions are selectable. Unknown future values
  from a project remain selectable throughout the draft. Changing function does
  not overwrite a custom name or infer a structural group.
- **Name:** blank text removes the custom override and displays the function name.
  Ordinary regions not included in structure retain their existing naming behavior.
- **Group:** None, an existing group, or New group. New labels use the first unused
  A...Z, AA... label; UUID is the persistent identity. Unchanged membership retains
  a stored variant, while changed membership clears it. Variant editing is not
  part of this phase.
- **Create:** make an ordinary region through the existing loop selection and
  **Save as Region** action. In its Edit form, enable **Include in Music Structure**.
  The existing region ID, range, color, comment and metadata survive; a new section
  gets an independent UUID. Overlap with musical sections is rejected. Unrelated
  ordinary regions may still overlap as before. Existing linked sections cannot
  be unlinked through this toggle.
- **Split:** only a strictly interior playback-marker position is accepted. Snap
  uses the existing Beat Grid settings when the editor opens; the captured value
  is displayed and does not follow later playback-marker movements. Left section
  and region identities remain; the right section and region receive new identities.
  Both parts keep the selected function/name and copy region appearance/comment.
  Both lose group/variant membership and confidence and become manual material.
- **Merge:** only the next chronological section with a shared boundary can merge.
  The existing four-ULP interaction tolerance accommodates floating-point boundary
  drift; substantive gaps cannot be filled. First section/region IDs and the saved
  first-section function/name/color/comment/metadata remain. The next section and
  its region are removed, including their separate details; the form explains this.
  Membership/variant/confidence are cleared and the merged section becomes manual.

Changed musical properties mark a section manual and clear confidence. Unchanged
Save preserves origin, confidence, existing variants, unused groups and the absence
of an edited snapshot. Actual edits prune unused groups without renumbering surviving
labels or replacing surviving UUIDs. Original automatic structure and analysis
provenance/artifacts remain intact.

The temporary loop's coordinates never change from these edits. If split/merge
changes or removes its linked region, only the active-region link is detached.
Undo/Redo restores notes, sections, selection and linkage together.

## Architecture and compatibility

`MusicStructureEditing` is a pure candidate transformation/validation helper.
`AudioPlayerViewModel+StructureEditing` coordinates source snapshots, note projection
and the existing Undo transaction. `StructureRegionEditor` renders a draft and
reports actions; it does not own persistent music structure.

A session captures lifecycle, source structure, notes, audio duration and split
position. Presentation and commit reject active audio import/structure analysis.
Commit also rejects a changed project/notes/structure snapshot, requiring the user
to reopen Edit. Projection validates the whole candidate before state mutation:
conversion attaches the existing note; merge removes the deleted linked note;
split creates the new projected note while preserving unrelated regions.

Persistence stays in `MusicStructureState.editedStructure` and existing linked
`TimecodedNote` storage. No project-format or domain-schema migration is required.
Manual-only projects can have an edited structure without automatic structure or
analysis metadata. No fingerprint is fabricated: new manual-only structure starts
unverified, using the existing identity-warning behavior. Audio replacement still
uses the existing lifecycle/invalidation rules.

All coordinates stay original audio seconds with half-open intervals. Beat Grid,
tempo, pitch, speed and grouping inference are unchanged. Existing edited-structure
protection against replacement by a new analysis/import remains in effect.

UI reuses theme colors, typography, spacing and region presentation. One semantic
editor-width token is added; no new configurable color is needed. Controls have
native help and accessibility labels. SwiftUI Picker tag behavior was checked
through Context7.

## Validation

Expanded regression run on 2026-12-07:

- **134 tests executed: 133 passed, 1 opt-in ML inference test skipped, 0 failures.**
- Twelve new editing tests cover pure operations, no-ops, future functions,
  group/variant semantics, invalid intervals/groups, manual-only persistence,
  conversion/split/merge, original analysis preservation, exact Undo/Redo,
  active-loop independence, appearance ownership, snapped captured split position,
  cross-namespace UUID collisions, stale sessions and busy/overlap atomic failure.
- Existing structure import/grouping/rhythm/refinement, region/loop/editing,
  artifact persistence, save/close and Beat Grid suites passed.
- Required plan, test, maintainability and Swift/UI reviews completed. The configured
  plan-reviewer model was unavailable, so its read-only review used a fallback agent.
  All actionable findings were fixed and tested.
- Full application build with existing bundled workers succeeded; `git diff --check` passed.
- Python and bundled inference code did not change; expensive model experiments
  were not rerun for this phase.

Reproduce focused tests:

```sh
SKIP_BUNDLED_SEPARATOR_HELPER=1 SKIP_BUNDLED_STRUCTURE_HELPER=1 \
xcodebuild test -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/music-structure-phase4 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/MusicStructureEditingTests \
  -only-testing:JammLabTests/ViewModelStructureRegionsTests \
  -only-testing:JammLabTests/ViewModelRegionLoopTests \
  -only-testing:JammLabTests/MusicStructurePersistenceTests
```

Full application build uses the same xcodebuild arguments with `build`, no
`-only-testing` filters, and without the helper skip environment variables.

Local test evidence:
`build/music-structure-phase4/Logs/Test/Test-JammLab-2026.12.07_10-38-35-+0200.xcresult`.
The native sheet workflow below is a manual acceptance checklist; automated
ViewModel tests do not claim a visual UI pass.

## Manual acceptance

1. Open a project with analyzed structure. Right-click a region in Inspector or
   the region lane, choose **Edit**, change Function and Group, and Save. Confirm
   the title uses Function only when no custom name is entered.
2. Set two related sections to the same group. Save/reopen the project; the group
   must persist. Undo/Redo must restore the prior assignments and identities.
3. Place the playback marker inside a section, then open Edit. Verify the displayed
   split position (including Snap). Click **Save and Split at Marker**. Check exact
   adjacency, inherited appearance and cleared groups; Undo restores the original.
4. Edit the left part and choose **Save and Merge with Next Section**. Verify the
   first section's details remain, the second is removed, and Undo restores both.
   The merge action must be disabled across a substantive gap.
5. Select a gap as a loop, right-click the loop and choose **Save as Region**. Edit
   the resulting ordinary region, enable **Include in Music Structure**, choose
   function/group and Save. Repeat without prior analysis in a fresh project.
6. Attempt to include an ordinary region overlapping an existing music section.
   The form must show the error without modifying structure, selection or history.
7. Rename/color ordinary regions and edit markers as before. Verify that Cancel and
   unchanged Save create no extra Undo step. Editing a saved section must not move
   a temporary loop. Save As and reopen to verify manual-only and edited structures.

## Files and remaining work

Created: domain editing helper, ViewModel editing coordinator/session, region editor
view, `MusicStructureEditingTests.swift`, this report and `technical-debt.md`.
Modified: `ContentView.swift`, `MainWorkspacePanels.swift`, `AppTheme.swift`,
`MusicStructure.swift`, `MusicStructureRegions.swift`, Xcode source/test registration
and `CHANGELOG.md`.

Phase 7's five operations are implemented. Remaining work is real-project manual
acceptance and fixes discovered there, plus independent grouping-quality evaluation
under MS-001. Automatic reanalysis/edited-result merging, manual variant editing and
regrouping after boundary changes are not silently added to this phase.
