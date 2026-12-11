# Security Policy

## Security Architecture

WiredDisplay is designed to run **100% locally** with **zero telemetry** and no cloud relay servers:

- **Transport & Encryption:** Video, audio, clipboard, file transfers, and input travel directly over USB‑C (`usbmuxd`) by default, or over encrypted local Wi‑Fi for already-paired devices. Every session uses an **Ed25519 / X25519** handshake with **6-digit SAS pairing** and **AES‑256‑GCM** authenticated encryption.
- **Input Safety:** Input from the iPad is disabled by default. While the Mac is locked, sleeping, or in a screensaver, clicks, drags, and keystrokes are blocked at the host (`InputGate`) so no tap or keystroke reaches the Lock Screen password field.
- **Biometrics (Opt-In Touch ID / Face ID):**
  - Approvals are signed inside the iPad's **Secure Enclave** (`BiometricAuthKey`).
  - The host PAM/Authorization bridge serves `root` only, verifies key files with hardened `openat`/`O_NOFOLLOW`/`fstat` checks, and always falls back cleanly to your Mac password if canceled or disconnected.
- **Clipboard Privacy:** Two-way Shared Clipboard automatically skips concealed/transient items from password managers.
- **Update Checks:** The host performs a read-only check against GitHub's public `releases/latest` API only; no device identifiers are sent.

## Supported Versions

Security fixes are provided for the latest released version of WiredDisplay.

## Reporting a Vulnerability

If you discover a security vulnerability (especially in `SecureChannel`, the PAM / `AuthorizationPlugin` bridge, or `SSHAgentServer`), please report it privately rather than opening a public issue:

- Use **GitHub Private Vulnerability Reporting** under the **Security** tab of this repository (`Security › Advisories › Report a vulnerability`).

Please include reproduction steps, affected version, and macOS/iPadOS versions. We will acknowledge reports promptly and coordinate a fix before public disclosure.
