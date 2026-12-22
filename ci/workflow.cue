// Source of .github/workflows/ci.yml. Edit this file, then run scripts/gen-ci.sh; the
// "generated" job fails when the committed YAML no longer matches it.
package ci

// Free GitHub-hosted runner; macos-latest is Apple Silicon. Intel macOS is not supported.
_runner: "macos-latest"

_checkout: {uses: "actions/checkout@v7"}
// Installs what mise.toml pins (cue, xcodegen), so CI and local runs use the same tools.
_mise: {uses: "jdx/mise-action@v5"}

_job: {
	"runs-on":         string | *_runner
	"timeout-minutes": int | *30
	steps: [...]
}

workflow: {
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
				name: "Workflow matches ci/workflow.cue"
				run:  "scripts/gen-ci.sh && test -z \"$(git status --porcelain .github/workflows/ci.yml)\""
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
			}, {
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
