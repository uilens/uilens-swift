package ci

// Builds and tests a release candidate and keeps it as an artifact of the run. It cannot publish:
// the token only reads, and a release needs the owner's decision (docs/release.md).
workflows: alpha: {
	name: "Alpha candidate"
	on: {
		workflow_dispatch: {}
		push: tags: ["v*"]
	}
	permissions: contents: "read"

	jobs: candidate: _job & {
		"timeout-minutes": 60
		steps: [_checkout, _mise, {
			name: "The tag names the version in the sources"
			if:   "github.ref_type == 'tag'"
			run:  "test \"$GITHUB_REF_NAME\" = \"v$(scripts/version.sh)\""
		}, {
			name: "Package tests"
			run:  "swift test"
		}, _xcodeSample, {
			name: "Release build carries no UILens code"
			run:  "scripts/check-release-isolation.sh"
		}, _package, _offlineSDK, {
			name: "Packaged desktop end to end"
			run:  "scripts/e2e-desktop.sh --require-all"
		}, {
			name: "Keep the candidate"
			uses: "actions/upload-artifact@v7"
			with: {
				name: "UILens-candidate"
				path: """
					.build/package/*.zip
					.build/package/SHA256SUMS
					"""
				"if-no-files-found": "error"
			}
		}]
	}
}
