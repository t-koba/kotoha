# Signed model catalogue audit

## Current boundary

`specs/model_manifest.schema.json` defines a model declaration (`publisher`, file digests, tasks, resource declarations and terms references). It does not define a catalogue envelope, repository identity, metadata freshness or rollback state, and its root rejects undeclared fields. The local-package path separately reads `model_manifest.sig`, verifies the exact manifest bytes against deployment-supplied Ed25519 keys, and requires the signed publisher identity to match the manifest. The default key list is empty, which disables package review until a deployment supplies trusted keys. That package-level check is not a catalogue protocol or repository trust lifecycle. The Android flow is user-selected; no catalogue client or background model download is implemented.

The remaining catalogue contract does not identify a publisher/repository, repository root trust and its rotation/revocation, how catalogue targets map to the model manifest and exact terms, or how metadata freshness and user-requested artifact transfer fit the explicit-consent and offline-import boundaries.

## Bounded standards review

The [TUF specification v1.0.37](https://github.com/theupdateframework/specification/blob/v1.0.37/tuf-spec.md) describes a framework for securing software update systems. It treats target files as opaque, does not define package formats or perform application-file updates, and says each configured repository must have trusted root keys shipped with the client. Its metadata can bind target-file identity and delegate trust, but it does not supply Kotoha's model/terms semantics or choose a model publisher.

This conclusion is limited to the fetched versioned source text, SHA-256 `87c7136231b8cb3355736d8e7cfe88380d030cb2994ea283a19e78e03fb171ff` (receipt `0be9cc41a756d3965f74254abd6c0569d10098ffc5de6e17510108e5af2715fd`). The source is external evidence, not a Kotoha implementation or endorsement.

## Decision

TUF may be evaluated later as a signed-update metadata framework, but it is not adopted as a model catalogue format. Signed-catalogue support remains open until Kotoha has a concrete repository and publisher, a provisioned and maintainable trust-root/key lifecycle, a schema mapping signed metadata to the existing manifest and full terms, and an integration contract for freshness, explicit user initiation, consent, transfer verification and offline local import. No catalogue parser, network client, transfer path or model adoption is implied by this audit.
