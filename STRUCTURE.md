# Structure

```
harbor/
├── Package.swift
├── Makefile
├── Sources/Harbor/
│   ├── HarborApp.swift
│   ├── Views.swift
│   ├── HarborSession.swift
│   ├── Theme.swift
│   ├── Models.swift
│   ├── RepoScanner.swift
│   ├── GitStateService.swift
│   ├── GitRemoteParser.swift
│   ├── HarborStore.swift
│   ├── Matcher.swift
│   ├── ProcessRunner.swift
│   ├── KeychainStore.swift
│   ├── Diagnostics.swift
│   ├── SentryReporting.swift
│   └── Info.plist
```

Runtime: `HarborApp` owns `HarborSession`. SQLite lives in `~/Library/Application Support/Harbor/harbor.sqlite`. Logs live in `~/Library/Logs/Harbor/`.
