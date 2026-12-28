// Source of .github/workflows/*.yml: one file for each entry of `workflows`, across the .cue files
// of this directory. Edit them, then run scripts/gen-ci.sh; the "generated" job fails when the
// committed YAML no longer matches.
package ci

import "strings"

// What scripts/gen-ci.sh reads to know the files to write.
names: strings.Join([for name, _ in workflows {name}], "\n")

// Free GitHub-hosted runner; macos-latest is Apple Silicon. Intel macOS is not supported.
_runner: "macos-latest"

_checkout: {uses: "actions/checkout@v7"}
// Installs what mise.toml pins (cue, xcodegen), so CI and local runs use the same tools.
_mise: {uses: "jdx/mise-action@v5"}

// Generated, so that the release isolation check covers the framework of the Xcode sample.
_xcodeSample: {
	name: "Generate the Xcode sample"
	run:  "mise exec -- xcodegen generate --spec Samples/XcodeApp/project.yml"
}
_package: {
	name: "Package UILens.app"
	run:  "scripts/package-app.sh"
}
_offlineSDK: {
	name: "The bundled SDK builds without a network"
	run:  "scripts/check-sdk.sh .build/package/UILens.app/Contents/Resources/SDK"
}

_job: {
	"runs-on":         string | *_runner
	"timeout-minutes": int | *30
	steps: [...]
}

workflows: ci: {
	name: "CI"
	on: {
		push: branches: ["main"]
		pull_request: {}
	}
	concurrency: {
		group:                "ci-${{ github.ref }}"
		"cancel-in-progress": true
	}
	permissions: contents: "read"

	jobs: {
		generated: _job & {
			// Needs no Mac, and hosted Macs are the ones that run short.
			"runs-on":         "ubuntu-latest"
			"timeout-minutes": 10
			steps: [_checkout, _mise, {
				name: "Workflows match ci/*.cue"
				run:  "python3 scripts/test-gen-ci.py && scripts/gen-ci.sh && test -z \"$(git status --porcelain .github/workflows)\""
			}]
		}

		macos: _job & {
			steps: [_checkout, _mise, {
				name: "Package tests"
				run:  "swift test"
			}, {
				name: "Sample stories and snapshot tests"
				// Goldens exist for one OS; on another the snapshot tests report skipped.
				run: "swift run uilens test --package Samples/DesignSystem/Stories"
			}, _xcodeSample, {
				name: "Release build carries no UILens code"
				run:  "scripts/check-release-isolation.sh"
			}, {
				name: "Hot reload end to end"
				run:  "scripts/e2e-reload.sh"
			}, {
				name: "Upload snapshot artifacts"
				if:   "failure()"
				uses: "actions/upload-artifact@v7"
				with: {
					name: "macos-snapshots"
					path: ".uilens/artifacts"
					"if-no-files-found": "ignore"
				}
			}]
		}

		desktop: _job & {
			steps: [_checkout, _package, _offlineSDK, {
				name: "Packaged desktop end to end"
				run:  "scripts/e2e-desktop.sh --require-all"
			}]
		}

		ios: _job & {
			"timeout-minutes": 45
			steps: [_checkout, _mise, {
				name: "Catalog, UIKit and snapshot tests on a simulator"
				run:  "scripts/ios-test.sh"
			}, {
				name: "Upload snapshot artifacts"
				if:   "failure()"
				uses: "actions/upload-artifact@v7"
				with: {
					name: "ios-snapshots"
					path: ".uilens/artifacts"
					"if-no-files-found": "ignore"
				}
			}]
		}
	}
}
