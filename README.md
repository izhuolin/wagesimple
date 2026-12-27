# WageSimple

A native SwiftUI salary calculator for iOS. It estimates monthly pay from a calendar of workdays, overtime, night shifts, allowances and deductions, with all figures editable in the app.

## Features

- Calendar-based overtime entry with batch selection
- Workday, rest-day and public-holiday overtime multipliers
- Night-shift, performance, full-attendance and position allowances
- Manual fields for other income, deductions and tax
- Optional cloud sync through a self-configured Appwrite project

## Build

Requires Xcode and XcodeGen. Generate the project from `project.yml`, then build the `WageSimple` scheme for iOS.

## Cloud sync (optional)

Sync is disabled until you fill in your own Appwrite endpoint, project, database and table identifiers in `Sources/SyncService.swift`. Do not commit real identifiers for a shared backend.

## License

MIT. See `LICENSE`.
