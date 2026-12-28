# Build FrameLit

## Requirements

- Apple Silicon Mac (`arm64`). The app's deployment target is macOS 26.0.
- Xcode with the macOS 26 SDK or newer for native SwiftUI Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`) and asset compilation with `actool`.
- Python 3 for the signing script and repository checks.
- For `make sign`, a valid Apple Development signing identity for team `ZNSTKHPLY3` in the login keychain.

FrameLit uses system frameworks and has no third-party package dependencies.

## Build and launch

```sh
make sign
open build/FrameLit.app
```

`make sign` compiles the app and its login helper, assembles the resources and signs both. Set `SIGNING_IDENTITY` to an exact identity name or SHA-1 fingerprint to select among matching certificates. The signer rejects missing or ambiguous identities and verifies the team and designated requirement. Distribution through a Developer ID signed installer or notarized app is not configured.

The source version and build number come from [Info.plist](../src/FrameLit/Resources/Info.plist).

For disposable development builds only, `make sign-adhoc` explicitly opts into ad-hoc signing. Do not install these over the authorized app: their designated requirement is tied to the specific build and cannot preserve Accessibility identity across rebuilds.

## Automated checks

Run from the repository root with a disposable build directory:

```sh
check_dir=$(mktemp -d /tmp/framelit-check.XXXXXX)
make BUILD_DIR="$check_dir" check
```

`make test` runs all 13 regression suites. `make check` also checks localization keys, asset references and documentation links. Test builds require no signing identity. See [Verification](VERIFICATION.md) for individual targets and macOS integration gaps.

## Permissions

Window positioning relies on the macOS Accessibility API. Grant Accessibility access to the app (and to the terminal running a test helper when that helper controls a test window). Keep the bundle identifier (`com.xxkingstuggle.FrameLit`), signing team and compatible designated requirement stable when updating `/Applications/FrameLit.app`. This allows macOS to recognize updates as the same app. Switching from the previous ad-hoc signature to the stable development signature can require one further manual grant. macOS can still require permission again if its privacy state or the signing identity changes. Do not reset or edit TCC to work around this. The project does not install third-party dependencies or services.

## Build products

`BUILD_DIR` defaults to `build/`. Test screenshots go under the selected directory as well. `GRID_EDITOR_ARTIFACTS` can redirect the grid editor's main capture set.

`make clean` removes the entire `BUILD_DIR`, which may contain local verification records. To remove the disposable check output from the example above:

```sh
make BUILD_DIR="$check_dir" clean
```

Do not commit the generated app bundle.
