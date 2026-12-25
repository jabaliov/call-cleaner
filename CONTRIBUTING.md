# Contributing

Bug reports, ideas, and pull requests are welcome.

## Never share real call data

Don't put real names, phone numbers, or screenshots of your call list in issues, tests, or commits. Use the sample screens (`--demo`) and numbers reserved for fiction, such as `+1 202 555 01xx` or `+44 20 7946 0xxx`.

## Layout

| Folder | Contents |
|---|---|
| `Core/` | Matching, rules, and schedule. Plain Swift with no interface, fully tested |
| `App/` | The app: `Engine` drives Phone, `Model` holds state, `Views` is the interface |
| `Tests/` | Tests for `Core` |
| `scripts/` | Test, build, sign, check, and install |

## Before a pull request

```bash
./scripts/test.sh            # unit tests
./scripts/check-privacy.sh   # looks for personal data and secrets
```

To see every screen without permissions, open the built app with one of these:

```bash
open -n "build/dd/Build/Products/Debug/Call Cleaner.app" --args --demo main
# main, welcome, step-access, step-contacts, step-choice, count, moved, shared, confirm, choices, new, access, nocontacts, add, once, locked, discreet
```

## Rules that keep people safe

1. A row is deleted only when it surely belongs to someone whose setting deletes it. When in doubt, skip it.
2. Nothing is deleted before the person chooses, and a setting that deletes more asks first.
3. Never press a control that isn't on the exact Delete list.
4. No new network connections, and no third-party packages without a discussion first.
5. The interface follows Apple's Human Interface Guidelines, in simple English.

## Permissions while developing

macOS ties Accessibility access to the app's signature. Run `./scripts/setup-signing.sh` once, and your permission survives rebuilds.
