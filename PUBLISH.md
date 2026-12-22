# Publish Harbor

1. Set `CFBundleShortVersionString` in `Sources/Harbor/Info.plist`.
2. Add a `## [X.Y.Z]` section to CHANGELOG.md.
3. `make dist` then `make tag`.
4. Sign with Developer ID and notarize before sharing outside this Mac.
5. Harbor is not sandboxed, so it is not a Mac App Store build.
6. Sentry DSN is empty until a `dev-mi` / `harbor` project exists. dSYM upload needs `SENTRY_AUTH_TOKEN`.
