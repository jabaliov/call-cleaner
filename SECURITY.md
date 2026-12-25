# Security

## Report a problem

Please use [private vulnerability reporting](https://github.com/jabaliov/call-cleaner/security/advisories/new), not a public issue. Only the latest version gets fixes.

## How the app limits itself

- It has Accessibility access, which is powerful. The code uses it only on the Phone app (`com.apple.mobilephone`). See [`App/Engine.swift`](App/Engine.swift).
- It never makes a call. To see whether a call you made was answered, it selects that row and reads its details. It does this only when Phone offers Call as a separate action, so selecting can't dial.
- To delete, it only uses controls whose label is exactly on the Delete list in [`Core/Matching.swift`](Core/Matching.swift).
- It reads the row again right before deleting. If the list moved, it stops.
- It has no command line, URL scheme, or network interface that other software could use to delete calls. Shortcuts you create yourself can run Clean Now.
- No third-party code. Hardened Runtime is on.
- Updates must match GitHub's SHA-256 checksum **and** carry the same signing certificate as the installed app.

The app isn't in Apple's sandbox, because sandboxed apps can't control Phone. It is signed with the project's own certificate and isn't notarized by Apple.

## Check a download

```bash
shasum -a 256 CallCleaner.zip     # compare with CallCleaner.zip.sha256 on the release page
codesign -d -r- "/Applications/Call Cleaner.app"
```

The second command should print this certificate fingerprint:

```
certificate leaf = H"b1ebc3dba9d2522dc33b817d3499e514efd67ff5"
```
