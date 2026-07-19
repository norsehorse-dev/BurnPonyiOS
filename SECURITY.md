# Security Policy

## Reporting

Report vulnerabilities to NorseHorse@norsehor.se. Please include enough
detail to reproduce. You can encrypt the report: a current PGP key is at
https://burnpony.app/pgp-key. Expect an acknowledgment within a few days;
please allow a reasonable window for a fix before public disclosure.

## Scope

The notes server (server/), the recipient viewer (server/public/viewer.html
and its parts in web/ and shared/), the iOS app (ios/), and the protocol
itself as specified in PROTOCOL.md.

## Non-vulnerabilities worth knowing in advance

These are documented limits of the design, stated on the product itself and
in PROTOCOL.md: a recipient can always copy, screenshot, or photograph a
revealed note (self-destruction limits exposure, it cannot un-share);
"burned" and "never existed" are deliberately indistinguishable through the
API (constant not_found responses are a privacy feature, not an information
leak); and the auto-hide timer is a courtesy on the recipient's device, not
an enforcement mechanism.
