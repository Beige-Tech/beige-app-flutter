# Find My Face visual fix plan

**Status** — Implemented. All 144 Find My Face tests passed and static analysis found no issues. Visual checks on iOS and Android are pending.

Keep photo actions visually consistent with the shared image picker and make the selected folders easy to read throughout upload and search. Preserve the existing rules for when users can pick photos or edit folders.

## 1. Match the camera and gallery icons

In the first screenshot, both buttons are disabled until a folder is selected. The shared `AppButton` sets a gold label and outline, while the icons inherit Flutter’s disabled grey. The camera glyph and icon sizes also differ from the [shared image picker](../../../lib/shared/widgets/app_image_source_picker_sheet.dart).

- [x] In [photo_source_buttons.dart](../../../lib/features/find_my_face/presentation/widgets/photo_source_buttons.dart), use `Icons.camera_alt_outlined` for **Take selfie** and keep `Icons.photo_library_outlined` for **Choose photo**.
- [x] Set both icons to 22 logical pixels and `AppColors.primary` (#E8D1AB) to match the picker and button labels. Keep the current outlined buttons and spacing.
- [x] Preserve the null callbacks, disabled semantics and “Choose at least one folder” guidance. Verify that the icons match the labels before and after folder selection.

## 2. Keep folder names readable during search

In the second screenshot, locking the controls disables the `InputChip`. The theme applies a grey fill (#5D5D5D) and Flutter dims the label. The selected folder remains important information while the search runs.

- [x] In [selected_folder_chips.dart](../../../lib/features/find_my_face/presentation/widgets/selected_folder_chips.dart), use a `Chip` with an optional `onDeleted` callback. While locked, omit removal and its tooltip. Keep the folder name visible as a read-only label.
- [x] Use the same pill shape, `AppColors.surfaceVariant` (#2A2A2A) fill, `AppColors.textPrimary` (white) label and explicit `AppColors.white15` border in both states.
- [x] Show “+N more” as a read-only chip while locked. Restore the action when editing is available. Preserve the two-folder limit and long-name ellipsis.
- [x] In [folder_select_field.dart](../../../lib/features/find_my_face/presentation/widgets/folder_select_field.dart), use `AppColors.white70` for the locked selection count. Keep the chevron muted and the field untappable.

## 3. Verify appearance and behavior

Extend [find_my_face_screen_test.dart](../../../test/features/find_my_face/presentation/screens/find_my_face_screen_test.dart) and check these states on iOS and Android using the [device QA checklist](FIND_MY_FACE_QA_CHECKLIST.md).

| State | Expected result |
| --- | --- |
| No folder selected | Both gold icons match their labels. Tapping either button does nothing. |
| One folder selected | Both photo sources work. The folder name is white on a dark pill and can be removed. |
| Upload or search in progress | Count and names remain legible. No remove controls appear. Neither the field nor “+N more” opens the picker. |
| Search cancelled or finished | Folder editing works again. The chip fill and label color stay consistent. |
| Three or more folders, long names, narrow screen and large text | Two folder chips and the correct overflow count fit without layout errors. |

Repeat the automated checks from the repository root.

```sh
flutter test --no-pub test/features/find_my_face
flutter analyze --no-pub lib/features/find_my_face test/features/find_my_face
```

Keep changes local to Find My Face. Leave the global theme, shared buttons, upload flow and search logic unchanged.
