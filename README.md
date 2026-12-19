# HR & DOCS V0.5.0

Source code, tests, build scripts, and deployment configuration for the HR & DOCS P07 DEV checkpoint.

The canonical Flutter source is in `lib/`, with tests in `test/`. The Cloudflare Worker is in `cloudflare/`; P07 migration and verification tools are in `migration/`. `Build_P06.ps1` generates the Flutter project and web assets locally. `wrangler.dev.json` targets the existing DEV environment. Do not treat its database ID as a credential; actual credentials belong in local environment variables or Wrangler secrets.

The application bundles El Messiri locally for Arabic and English on Web and Windows. The four static weights in `assets/fonts/` are derived from the [official variable font](https://github.com/google/fonts/tree/main/ofl/elmessiri) and are distributed with its OFL license. `Prepare_Web_Fonts.ps1` verifies their hashes and copies them into generated Flutter projects without downloading fonts.

See [the current resumption point](docs/RESUME.md) before any further DEV work. The repository includes aggregate historical test evidence and the original source checksum manifest. It omits local HR records, attachments, database exports, backup archives, private row-level reports, generated build output, and credentials.
