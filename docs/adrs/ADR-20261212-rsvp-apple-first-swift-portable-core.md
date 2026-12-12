---
id: ADR-20261212-rsvp-apple-first-swift-portable-core
status: accepted
scope: spec
created_at: 2026-12-12
updated_at: 2026-12-13
source_workstreams: []
source_issues: []
related_specs: [SPEC-rsvp-mac-standalone-app]
related_guides: [GUIDE-rsvp-clipboard]
supersedes: ""
superseded_by: ""
---

# Decision: Apple-first native Swift app with a portable, fixture-guarded core

## Context

The owner intends to publish the reader to general knowledge workers, validate its effect first with a limited beta among acquaintances and later through a landing page, and then consider a sale. The current product only runs on the author's machine: a Raycast extension (JavaScript) launches an ad-hoc signed Swift reader built with `swiftc`, the reader is one 1,770-line AppKit file (`assets/rsvp.swift`) that mixes tokenizing, timing, LLM calls and UI, and there is no settings screen, onboarding or binary distribution.

The owner wants Mac and iPhone to work as one product and would like Windows eventually, but Windows (and iPhone) will only be decided after demand is validated on the Mac. The owner asked whether to rewrite in Rust for efficiency or stay in Swift. The compute is trivial, so performance does not motivate a rewrite; the real gaps are app shell, settings, onboarding and distribution, all of which are UI work.

## Decision

- Stay in Swift and optimize for Apple platforms. Phase 1 targets macOS 26.4 or later on Apple silicon only.
- Build with an Xcode project on the free Xcode (no paid Apple Developer Program), so FoundationModels macros (`@Generable`) and String Catalogs are available. Command Line Tools alone lack the `FoundationModelsMacros` plugin and the localization tools.
- Rebuild the Mac product as a standalone SwiftUI app with the menu bar and a global hotkey as its entry. The Phase 1 spec ([SPEC-rsvp-mac-standalone-app](../specs/SPEC-rsvp-mac-standalone-app.md)) retires the Raycast extension and adds no Services menu item.
- Rewrite the reader view in SwiftUI during that rebuild, so a later iPhone app (starting as a share-sheet companion) can reuse it. AppKit does not run on iOS.
- Split the code into a UI-free core (tokenizing, timing, quiz parsing, reading metrics), provider adapters (see [ADR-20261212-rsvp-llm-provider-adapters](ADR-20261212-rsvp-llm-provider-adapters.md)) and the app UI.
- Make the core's behavior a contract in golden fixtures (JSON), split into two layers: a platform-neutral layer (timing from a chunk sequence, URL removal, quiz parsing, question-count rule) that every implementation must match exactly, and an OS-dependent layer (NaturalLanguage-based Japanese chunking) treated as a per-OS-version regression test, because NLTagger output can change between macOS versions.
- Compare Apple NaturalLanguage with BudouX for Japanese chunking within Phase 1 and adopt the better one (owner's side-by-side judgment). NaturalLanguage is the main piece that cannot be reproduced on Windows; if BudouX wins, chunking moves into the platform-neutral fixture layer.
- Defer any Rust core. Revisit only when Windows work starts, and choose a Rust core (UniFFI) if Windows UI is built with Tauri or if core logic has grown enough that a second implementation is not worth it; otherwise reimplement the core against the same fixtures.

## Alternatives Considered

- Rust core now (UniFFI for Apple, native or Tauri UI elsewhere): adds xcframework/UniFFI build and debugging cost every day while Windows is undecided, and the shared part is only a few hundred lines that are cheap to port later.
- Cross-platform UI framework (Tauri, Flutter, React Native): weakens the Mac/iPhone integration the owner wants (menu bar, share extension, CloudKit, Handoff) and makes Apple Foundation Models harder to reach.
- Keep the Raycast extension as the product: limits users to Raycast owners and cannot reach iPhone.
- Swift on Windows: no mature UI framework there, so the UI would still be rewritten.

## Consequences

### Positive

- Fastest path to the missing UI work, and Mac/iPhone share SwiftUI views, Apple Foundation Models and Keychain. StoreKit and CloudKit would also be shared, but both need entitlements from the paid Apple Developer Program, which Phase 1 does not use.
- The golden fixtures pay off immediately as regression tests for the SwiftUI reader rewrite, whether or not Windows ever happens.
- The Windows decision stays open and is made on demand evidence.

### Negative or Follow-up

- Windows, if pursued, needs a new UI and a second core implementation or a port to Rust.
- When the standalone app's entry and settings are specified, [ADR-20260927-raycast-extension-speed-preferences](ADR-20260927-raycast-extension-speed-preferences.md) and [ADR-20260930-rsvp-launch-reader-app-bundle](ADR-20260930-rsvp-launch-reader-app-bundle.md) are expected to be superseded by a new ADR; they stay in force until then.
- Phase 1 distributes a zip without Developer ID signing or notarization (zero cost); see the Phase 1 spec for the mitigations and the deferred public-beta distribution.

## Links

- Source: product-direction discussion of 2026-12-12; current policy in [SPEC-rsvp-mac-standalone-app](../specs/SPEC-rsvp-mac-standalone-app.md).
- Related: [ADR-20260926-large-type-rsvp-script-command](ADR-20260926-large-type-rsvp-script-command.md) (original native Swift design), [GUIDE-rsvp-clipboard](../guides/GUIDE-rsvp-clipboard.md) (current behavior, unchanged by this decision).
