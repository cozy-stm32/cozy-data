# Contributing

Vendors publish driver packages in their own repositories and propose manifests in a pull request targeting `next`.

Maintainers review and practically validate changes in `next`. To promote an approved change independently, a maintainer prepares a separate branch and opens a pull request targeting `main`.

## Submit a package release

Copy `cozy-release.json` from your published Git tag to `manifests/<vendor>/<package>.json`. For example, TestDevices contributes one file, `manifests/ru.gria.test.primitives/TestDevices.json`, with entries for both Button and LED. Keep the filename when updating the package. The release tool generates the JSON array even for a single device.

Each device supplies its schema version, namespaced ID, name, category, pins, buses and code source. The directory name matches the part of the device ID before the final dot. All Git-backed devices in a release reference the same repository and tag and each names its Swift library product. A release may include configuration-only devices. Private packages use the same format.

Every pull request to `next` or `main` runs **Validate manifests** on the resulting catalog. Open the check summary to see file paths, fields and errors. The check reads product references in the JSON. The release tool verifies the named products against your Swift package before tagging. CI does not download drivers or require vendor credentials.

Run the same check locally from the catalog root with Swift 6:

```sh
swift scripts/validate-catalog.swift
```
