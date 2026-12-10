# Signed model catalogue audit

## Current boundary

`specs/model_manifest.schema.json` defines a model declaration (`publisher`, file digests, tasks, resource declarations and terms references). It does not define a catalogue envelope, a signature field, trusted signing keys, repository identity, metadata freshness or rollback state. Its root rejects undeclared fields. The current Android flow accepts a user-selected local package; no catalogue client or background model download is implemented.

The design requirement to verify the signed bytes before parsing is not yet an implementable contract: it does not identify a publisher/repository, the trust root and its rotation/revocation, how signed targets map to the model manifest and exact terms, or how metadata updates and user-requested artifact transfer fit the explicit-consent and offline-import boundaries.

## Bounded standards review

The [TUF specification v1.0.37](https://github.com/theupdateframework/specification/blob/v1.0.37/tuf-spec.md) describes a framework for securing software update systems. It treats target files as opaque, does not define package formats or perform application-file updates, and says each configured repository must have trusted root keys shipped with the client. Its metadata can bind target-file identity and delegate trust, but it does not supply Kotoha's model/terms semantics or choose a model publisher.

This conclusion is limited to the fetched versioned source text, SHA-256 `87c7136231b8cb3355736d8e7cfe88380d030cb2994ea283a19e78e03fb171ff` (receipt `0be9cc41a756d3965f74254abd6c0569d10098ffc5de6e17510108e5af2715fd`). The source is external evidence, not a Kotoha implementation or endorsement.

## Decision

TUF may be evaluated later as a signed-update metadata framework, but it is not adopted as a model catalogue format. Signed-catalogue support remains open until Kotoha has a concrete repository and publisher, a provisioned and maintainable trust-root/key lifecycle, a schema mapping signed metadata to the existing manifest and full terms, and an integration contract for freshness, explicit user initiation, consent, transfer verification and offline local import. No catalogue parser, network client, transfer path or model adoption is implied by this audit.
