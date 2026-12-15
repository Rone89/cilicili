# Development handoff

Read [the development status](docs/DEVELOPMENT_STATUS.md) before continuing work. After each work round, update completed work, pending tasks, test conclusions, branch and commit in that file. Keep implemented, verified and device-pending results distinct. Do not develop comment IP display or merge PRs without explicit user instruction.

# Local device workflow

Follow [the local device workflow](docs/local-device-development.md): daily code changes, tests and log analysis run on the Mac; build locally and directly install the signed app on the iPhone. Always install to the test iPhone via `make device-install` (or `./scripts/install_device.sh`, with `SKIP_BUILD=1 ./scripts/install_device.sh` when re-signing an existing `.app` without rebuilding). Use GitHub for commits/backups and full cloud regression at important milestones. Do not wait for a cloud IPA on every iteration. Keep signing overrides local.

# Version & build number rules

- Before building/compiling new code changes (simulator/device `xcodebuild` or release IPA build), increment `CURRENT_PROJECT_VERSION` by 1 across all 6 target build configurations in `bili.xcodeproj/project.pbxproj`.
- **Do NOT increment `CURRENT_PROJECT_VERSION` when a request only installs to the physical device or simulator without code changes** (e.g., `安装真机`, `安装模拟器`, `安装 duo`, even if a fresh compile is required) or when re-signing an existing `.app` without recompiling (`SKIP_BUILD=1`).
- Keep `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` synchronized across `bili`, `biliTests`, and `biliUITests` (both Debug and Release).

# Xcode build cache rules

Follow [the build-cache guide](docs/build-cache.md) for every Xcode build, test, archive, or IPA workflow.

- Reuse `build/DerivedData/Xcode-<major>` across commits, tasks, Debug/Release, simulator, and device builds. Resolve the active path with `python3 Scripts/build-cache.py path`.
- For command-line Xcode work, use `python3 Scripts/build-cache.py run -- xcodebuild ...`; it supplies `-derivedDataPath` and serializes writers. The existing `Scripts/build-*.sh` entry points do this automatically.
- Do not create a permanent DerivedData directory named after a task, experiment, branch, or commit. Do not clean the shared cache as routine maintenance.
- Use `python3 Scripts/build-cache.py run --temporary <label> -- xcodebuild ...` only for a parallel task or a real cache conflict. It uses `build/Temp/DerivedData/`, removes the cache on success, and retains a failed cache for diagnosis.
- Run `python3 Scripts/build-cache.py clean` to preview eligible temporary-cache cleanup. Add `--execute` to remove marked, unlocked caches older than seven days. Never manually delete an active cache or use this tool to remove release artifacts.
- With XcodeBuildMCP, set the session `derivedDataPath` to the output of `python3 Scripts/build-cache.py path` before building; the tool injects that option itself, so do not repeat it in `extraArgs`. Do not start another build against the shared path until it finishes. Keep parallel builds on separate temporary paths.
- For simulator development and validation, default to the existing local iPhone 18 Pro Max simulator running iOS 27.0. Use the iPhone Duo simulator (iOS 27.1) **only** when the user explicitly asks to test iPhone Duo; for all other work, stay on iPhone 18 Pro Max and do not create, clone, boot, or switch to other simulators unless explicitly requested.
- Keep `.xcarchive`, IPA, dSYM, signing configuration, and release files in their existing release locations. Do not change signing identity, profiles, bundle identifiers, or release settings as part of cache work.

# Root TabBar visibility & transition rules

- Root `TabBar` push/pop visibility is owned exclusively by `NativeRootTabBarTransitionSource` (`bili/Sources/App/NativeBottomBarVisibility.swift`) via `tabBarController.setTabBarHidden(isDetailPresented || hidesRootTabBar, animated: animated)`.
- **Never** add `.toolbarVisibility(.hidden, for: .tabBar)` or `.toolbar(.hidden, for: .tabBar)` on pushed secondary/detail views, and **never** replace `setRootTabBarHidden` with declarative `.toolbarVisibility(.hidden, for: .tabBar)` or post-pop `tabBar.alpha` fades:
  - Using `.toolbarVisibility(.hidden, for: .tabBar)` alone causes iOS 26/27 `NavigationStack` to keep `tabBar.isHidden = true` until after the pop transition finishes and then flash the `TabBar` in abruptly.
  - Mixing `.toolbarVisibility(.hidden, for: .tabBar)` on any pushed view alongside `setTabBarHidden` causes a dual-ownership conflict that nulls `UITabBarController._observingScrollView` on pop and breaks `.tabBarMinimizeBehavior(.onScrollDown)`.

# Per-step local commit checkpoints

- After completing each requested change (and its verification), create a **local** git commit so every step can be cleanly inspected or rolled back.
- Stage only the files modified for the current request (`git add <paths>`). Never blindly run `git add -A` when unrelated uncommitted changes already exist in the working tree; if a pre-existing dirty file overlaps with the files to edit, note it or ask before mixing changes.
- Keep commits local by default — do **not** run `git push` unless explicitly instructed by the user.
- Use a concise, descriptive commit message (e.g., `feat(...)`, `fix(...)`, `refactor(...)`, `docs(...)`, `chore(...)`) and include the short commit hash in the final response so the user knows the exact rollback point.
- Never commit local signing overrides, credentials, build caches, or temporary files.
