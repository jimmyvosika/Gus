# GUS Agent Experiment Verification — Batch 4

## 1. Verification Verdict

Batch 4 is largely implemented as reported and is coherent in UI presentation, but one important correctness gap remains: mixed-account multi-select messaging can overstate what execution actually does.  
Verdict: **Ready with small follow-up** (not fully clean "ready to merge" yet).

## 2. Branch Verified

- Verified branch: `stew/gus/ec0a5cd9`
- Base for diff review: `main`
- HEAD during verification: `572a4ab`

## 3. Diff Scope Summary

Actual diff vs `main` is bounded to the reported feature scope:

- `GUS_AGENT_EXPERIMENT_REPORT.md`
- `Gus/ViewModels/EmailInboxViewModel.swift`
- `Gus/ViewModels/EmailCommandBarViewModel.swift`
- `Gus/Views/Components/EmailSidebarView.swift`
- `Gus/Views/Email/EmailCommandBar.swift`
- `Gus/Views/MainWindow/EmailInboxView.swift`
- `GusTests/EmailCommandBarContextTests.swift`

`git diff --stat main...stew/gus/ec0a5cd9`:
- 7 files changed, 461 insertions, 15 deletions
- No unrelated feature/refactor changes detected in tracked files.

## 4. Claim-by-Claim Assessment

### 1) Single source of truth

- **Partially true.**
- `EmailDisplayContext` is a good central display model in `EmailInboxViewModel`, and it is pushed to command bar via `syncCommandBarListContext`.
- But command bar still maintains parallel scope-related state (`currentFolderName`, `activeAccountDisplayName`, `activeAccountID`) and still renders from both sets.
- Conclusion: improved centralization, but not a strict single source of truth across all display surfaces.

### 2) Scope sync correctness

- **Mostly good, with a plausible stale edge.**
- Sync is triggered on message changes, list truncation changes, selection changes, and account changes.
- Filter/folder changes currently update `currentFolderName` directly but do not call `syncCommandBarListContext` immediately.
- In practice this is often corrected by subsequent message refresh, but there can be short-lived stale `displayContext` in command-bar-derived surfaces.

### 3) All-accounts behavior

- **Yes, materially improved and coherent.**
- Sidebar, list scope header, command chip, and response area now distinguish all-accounts mode from single-account mode clearly.
- Edge caveat: all-accounts display can imply wider action scope than actual execution path in some mixed-account cases (see item 4).

### 4) Mixed-account selection

- **UI warning is clear, but behavior can mismatch execution reality.**
- UI now surfaces mixed-account state (`N accounts`, orange warnings), which is good.
- However, execution path uses account-scoped executor (`EmailActionExecutor` initialized with a single `accountID` and lookups filtered to that account), so selected IDs from other accounts may not actually be acted on.
- This creates a truthfulness gap: text can imply "actions apply across N accounts" while execution may effectively be single-account scoped.

### 5) Command bar scope honesty

- **Improved materially** for account-count and list-cap wording.
- Remaining concern: the mixed-account warning language can still overpromise actual action scope due to account-scoped execution.

### 6) Low-risk merge

- **Low-to-moderate risk with one notable correctness concern.**
- Positive: bounded diff, additive UI/context changes, focused tests pass.
- Concern: hidden coupling between context messaging and executor account scope can cause user trust issues in multi-account selection flows.

### 7) Test adequacy

- Added tests are meaningful for display/context formatting and command-footnote behavior.
- Build and focused tests pass.
- Missing high-value test: integration/behavior test proving multi-account selected IDs are executed (or intentionally not executed) consistently with warning text.

## 5. Risks / Concerns

1. **Mixed-account execution mismatch (primary concern):** UI wording implies cross-account action scope that executor may not honor.
2. **Not a strict SSoT yet:** command bar still carries parallel context fields.
3. **Potential short stale window:** filter/folder changes do not always force immediate `displayContext` sync path.
4. **No test directly pinning end-to-end mixed-account action semantics.**

## 6. Test / Build Results

Commands run during verification:

1. Build:
- `xcodebuild -project "Gus.xcodeproj" -scheme "Gus" -destination "platform=macOS" build`
- Result: **BUILD SUCCEEDED**

2. Focused tests (reported set):
- `xcodebuild -project "Gus.xcodeproj" -scheme "Gus" -destination "platform=macOS" test -only-testing:"GusTests/EmailCommandBarContextTests" -only-testing:"GusTests/EmailCommandBarViewModelTests"`
- Result: **TEST SUCCEEDED**
- Executed: 18 tests, 0 failures

3. Nearby targeted sanity test:
- `xcodebuild -project "Gus.xcodeproj" -scheme "Gus" -destination "platform=macOS" test -only-testing:"GusTests/EmailActionExecutorTests"`
- Result: **TEST SUCCEEDED**
- Executed: 4 tests, 0 failures

## 7. Top 5 Manual Checks

1. **All-accounts + multi-account selection execution truth check**  
   In all-accounts mode, select messages from 2+ accounts, run one bulk action, and confirm exactly which messages changed. Verify UI wording matches real execution scope.

2. **Single-message rebinding in all-accounts mode**  
   Select one message from account A, then one from account B; verify command bar account label/chip rebinding is immediate and always accurate.

3. **Filter/folder transition coherence**  
   Rapidly switch filter and folder while command bar is visible; verify scope header/chip/footnote never show stale account/folder context.

4. **Mixed-account warning consistency across surfaces**  
   Confirm orange mixed-account indicators and warning text appear consistently in both command chip and triage panel only when truly mixed.

5. **List-cap + account-scope messaging under large lists**  
   In all-accounts mode with many rows loaded, verify cap/truncation wording remains truthful and does not imply broader execution than available context.

## 8. Recommendation

**Ready with small follow-up.**

Reason: Feature is mostly correct and bounded, but before merge you should align mixed-account warning text with actual execution semantics (or align execution with text), then add one integration test pinning that behavior.
