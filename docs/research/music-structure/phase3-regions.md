# Music structure through existing regions

## Confirmed scope

The project owner replaced the proposed Structure Track with the existing region UI. Musical sections appear in the Inspector and existing region lane, and use existing selection, locate/loop, rename, range, color, deletion and Undo/Redo actions. No extra track, ML invocation, boundary refinement, structural clustering or new region editor was added.

Implementation branch: `feature/music-structure-regions`, based on Phase 2 commit `9f2e0fe`. No commits were created by the implementation task.

## Ownership and persistence

`MusicStructureState.effectiveStructure` is authoritative for musical section IDs, coordinates, function and name. `TimecodedNote.structureSectionID` is an optional typed link. Linked notes are region projections; their color, custom color, comment and region ID are retained in existing Notes storage. Ordinary notes/regions have no link and remain independent, even if they overlap a section.

`MusicStructureRegions` validates links and regenerates linked region time, duration and title from the domain. Missing projections are valid for Phase 2 documents and are materialized on decoding. Duplicate/dangling links or links attached to markers are rejected. Saving projects also validates/reprojects notes. Project format remains additive version 16; documents without structure are unchanged. Do not resave structure-region projects in older builds that do not understand their links.

Region identities normally start as section UUIDs, then survive save/open and Undo. Renaming or moving a linked region updates an edited copy of the structure, clears that edited section's confidence, and marks its musical origin manual. Automatic analysis and original provenance stay intact. Color changes retain musical origin but create an edited snapshot to protect appearance from reimport. Deleting the last section produces an explicitly empty edited structure. New ordinary regions are not automatically added to musical structure.

Linked updates validate the candidate before mutating the region or clearing active-loop linkage. Linked sections cannot overlap one another: an overlapping edge/body drag is silently rejected, retaining the last valid position without changing structure, loop, dirty state or Undo. Other invalid edits still display an error and leave state unchanged. Ordinary regions retain their previous overlap behavior. Manual movement uses existing snap settings, but only changed endpoints are snapped for linked regions. A stationary endpoint keeps its canonical section time, including when region time + duration has floating-point round-trip drift. Interaction comparisons allow four ULPs at the endpoint scale (at least one second) to retain the stationary endpoint across continuous drag events; domain validation is not relaxed. A no-op drag creates no edited structure or Undo entry. Imported coordinates are never snapped. Renaming changes the custom display name, not functional classification.

The existing `ProjectEditableState` now includes structure and its transient identity verdict. Import, edit, color and deletion therefore participate in the same Undo/Redo mechanism as ordinary regions. There is no independent history or background synchronization observer.

## Import behavior

File → **Import Music Structure...** selects a Phase 1 `result.json` for the currently loaded audio. It is disabled without audio, during media loading or while another UI import is pending. The command uses an `NSOpenPanel` limited to JSON, a security-scoped background file read, and the existing importer/content hash validation.

A request token covers file reading, hashing and application. Later requests, Undo/Redo and audio lifecycle changes invalidate older requests. Failure leaves current notes and structure intact. Successful import replaces only linked region projections, preserves ordinary regions, clears stale selection/active-region references, and does not move the temporary loop. When edited structure exists, import is rejected with an explanation; Undo can return to an unedited state. There is no destructive overwrite/merge flow.

Missing analyzer fingerprints remain unverified after reopening; the Inspector displays a persistent informational message. Optional artifacts remain optional and are not copied/loaded by this action. No new theme colors were introduced: initial function colors use the existing configurable region palette.

## Short sections and looping

Very short sections (including the real fixture's approximately 7 ms final section) retain exact stored and interaction coordinates. Linked edits have no extra duration minimum beyond the domain requirement of strictly positive length, so dragging does not silently enlarge them to the ordinary 0.5-second region minimum. Zero-width edits are rejected atomically. Standard minimum pixel/hit-target dimensions still apply at low zoom levels.

Loop activation deliberately retains the existing region loop behavior: a section shorter than 0.5 seconds activates a minimum-length loop. This does not alter its musical boundaries. Exact sub-0.5-second loops and broader playback changes are outside this task.

## Manual verification

1. Run the `JammLab` scheme from Xcode on this branch. Open the exact audio file used to produce an existing Phase 1 result (the fingerprint is based on file bytes).
2. Create an ordinary practice region. Choose File → Import Music Structure... and select its `result.json`.
3. In Inspector → Regions, verify that musical sections appear and the practice region remains. Verify matching positions on the existing region lane; zoom and scroll without changing times.
4. Use existing click/context actions to activate a section loop, locate it, rename it, change its color, and drag a boundary into a gap. Confirm the temporary loop does not move when editing saved boundaries.
5. Try moving a boundary into another structure section: expect movement to stop at its last valid position, without an error dialog or changed loop. Ordinary practice regions may still overlap.
6. Exercise Undo/Redo for import, rename, movement, color and deletion. Delete all linked sections, save/reopen, and verify they remain absent. Undo before closing can restore them; Undo history itself is not persisted.
7. Save/reopen a project with edited sections: verify names, boundaries, colors and ordinary regions. Reimport after edits must be rejected rather than replace them. Reimport before edits replaces the linked set without duplicates.
8. Try malformed JSON or a result for different audio: expect an error without losing current regions. Import a result lacking a source fingerprint only if intentionally testing unverified identity; expect the Inspector message.
9. Open a Phase 2 project with structure but no region projections: regions should appear and the project should initially be clean. Existing projects without structure should behave normally.

No commercial audio or ML weights are added to Git. The checked-in Phase 1 fixture requires the original matching audio for UI import; it is not a standalone playable demo.

## Automated verification

New suites:

- `MusicStructureRegionsTests`: projection, exact short sections and interaction geometry, invalid links, real-result migration/style round trip, empty edited structure.
- `ViewModelStructureRegionsTests`: import/edit/delete/Undo/Redo, exact coordinate assertions, overlap atomicity, reimport selection behavior, color and range persistence, reverse-order file reads, Undo during pending read, actual file reads and failures, Phase 2 clean-open migration.

Run from repository root (no ML runtime required):

```bash
SKIP_BUNDLED_SEPARATOR_HELPER=1 xcodebuild test \
  -project JammLab.xcodeproj -scheme JammLab \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/music-structure-phase2 \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
  -only-testing:JammLabTests/MusicStructureRegionsTests \
  -only-testing:JammLabTests/ViewModelStructureRegionsTests \
  -only-testing:JammLabTests/ViewModelRegionLoopTests \
  -only-testing:JammLabTests/ViewModelEditingStateTests
```

The expanded regression run additionally includes the four Phase 2 suites, `ProjectStateNormalizerTests`, `TimelineProjectLogicTests`, `ViewModelProjectRestoreTests`, `ViewModelProjectSaveCloseTests`, both `ProjectPersistenceCoordinator` suites, `ProjectArtifactStoreTests`, `BeatGridAndTempoMapTests`, and `ViewModelVideoProjectPersistenceTests`. Logs are under `build/music-structure-phase2/regions-final.log` with XCTest result bundles under `Logs/Test/` in that directory.

**Final automated result:** 96 Swift tests passed, zero failures (12 new region-structure tests plus 84 existing/Phase 2 tests). `git diff --check` passed. The native menu/drag workflow has not been manually exercised in this task; use the checklist above for that UI acceptance pass. Phase 1 Python code was unchanged, and inference/benchmarks were not rerun.

Read-only plan, test, maintainability and Swift reviews were performed. The plan reviewer model was unavailable, so the read-only plan review used the default agent. Review findings were addressed: coordinate assertions around edit/Undo/Redo/save, real file-read failure tests, and short-section interaction geometry. The existing minimum loop duration was intentionally retained rather than expanding playback scope.

## Files

Created:

- `JammLab/Models/MusicStructureRegions.swift`
- `JammLab/Services/StructureAnalysisDocumentService.swift`
- `JammLabTests/MusicStructureRegionsTests.swift`
- `JammLabTests/ViewModelStructureRegionsTests.swift`
- `docs/research/music-structure/phase3-regions.md`

Modified:

- `JammLab/Models/TimecodedNote.swift`: optional section link and exact short-region geometry helpers.
- `JammLab/Models/JammLabProject.swift`: validate and project linked notes at serialization boundaries.
- `JammLab/Models/ProjectStateNormalizer.swift`: preserve domain-controlled linked intervals.
- `JammLab/Models/ProjectEditableState.swift`: shared Undo snapshots include structure.
- `JammLab/ViewModels/AudioPlayerViewModel+MusicStructure.swift`: file import, lifecycle and linked edit boundary.
- `JammLab/ViewModels/AudioPlayerViewModel+Markers.swift`: route linked edits before region mutation.
- `JammLab/ViewModels/AudioPlayerViewModel+UndoDirty.swift`: atomic structure Undo/Redo and request invalidation.
- `JammLab/ViewModels/AudioPlayerViewModel+Project.swift`: invalidate pending imports on source/project changes.
- `JammLab/ViewModels/AudioPlayerViewModel.swift`: observable import status.
- `JammLab/JammLabApp.swift`: File menu import command.
- `JammLab/Views/Components/InspectorSidebarView.swift`, `JammLab/Views/MainWorkspacePanels.swift`: unverified identity information.
- `JammLab/Views/RegionInteractionOverlay.swift`: exact geometry and drag minimum for short linked regions.
- `JammLab.xcodeproj/project.pbxproj`: source/test membership.
- `CHANGELOG.md`: user-facing entry.


### Follow-up: false overlap during edge edits

Fixed `updateRegionRange` snapping the untouched edge of an off-grid imported section. Tests cover start-only/end-only inward changes with adjacent sections and Snap enabled, plus no-op/unchanged-end floating-point drift. Targeted result: 24 tests passed, zero failures (`build/music-structure-phase2/regions-edge-fix.log`). The owner subsequently confirmed that intentional overlap should be silently blocked during editing rather than show a dialog. Import/persistence validation remains strict.

### Follow-up: silently block overlapping movement

Range-edit overlap now returns a rejected edit without setting or clearing the application's error message. The region remains at its last valid position; no section, loop, dirty-state or Undo changes occur. Other validation failures remain actionable errors. Targeted verification: **39 tests passed, zero failures** (`build/music-structure-phase2/regions-overlap-block.log`), including repeated rejected edge/body movement after a valid edit, no extra Undo entries, import and persistence regression suites.
