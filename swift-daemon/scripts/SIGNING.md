# Signing identity — one-time setup (human clicks only)

TCC (Accessibility) grants follow the codesigning identity. Adhoc rebuilds
reset trust — so a stable self-signed identity must exist **before** the
first grant (decisions Q11/Q23). This is the only step in the build you must
do yourself.

## Create the certificate (Keychain Access)

1. Open **Keychain Access** → menu **Certificate Assistant → Create a Certificate…**
2. Name: `QuietButton Local Signing`
3. Identity Type: **Self Signed Root**
4. Certificate Type: **Code Signing**
5. Check **Let me override defaults**, then:
   - Validity Period: **3650 days** (10 years)
   - Key Size: 2048-bit RSA
   - Key Usage **and** Extended Key Usage: leave defaults (code signing)
6. Save to **login** keychain. When macOS asks, allow Keychain Access to use
   the new certificate (enter your login password).

## Verify

```sh
security find-identity -v -p codesigning | grep QuietButton
```

Expect one line ending in `QuietButton Local Signing` (this machine now
signs with the `Tim Magoun Code` identity instead — `scripts/build.sh`
defaults `SIGN_IDENTITY` to that). If it's missing, Keychain Access likely
placed it in the System keychain — redo it into the login keychain.

## Notes

- Never delete/recreate this certificate: every recreation is a new identity
  and silently resets the Accessibility grant.
- No Apple Developer enrollment needed: distribution/notarization is out of
  scope for this single-machine tool.
