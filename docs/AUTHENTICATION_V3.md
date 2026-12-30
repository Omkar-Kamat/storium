# Storium V3 — Linux authentication

**Mandatory; implementation proposal pending Phase 0.** User requirement: stop repeatedly entering the Linux administrator password for related maintenance. The V2 export describes package operations using pkexec; the current root cause, exact prompt paths and packaging support must be audited before implementation.

## Experience

The normal-user Flutter UI offers “Unlock system maintenance” only when required. Prefer a native Polkit prompt once per approved bounded maintenance session, or once per approved batch. Reuse authorisation only for supported in-scope operations. APT, system Snap/Flatpak maintenance and supported privileged package cleanup are candidate actions; user-scoped maintenance and scanning are password-free whenever possible. No unsupported operation inherits privileges automatically.

Show “Admin session active” when a valid session exists; offer “Lock now” and clearly communicate expiry and cancelled/denied requests. Proposed settings (subject to security review): per-operation, per-session (recommended) or per-approved-batch authentication; inactivity timeout choices 5, 15, 30, 60 minutes, with proposed default 15 minutes and screen-lock revocation enabled. Enforce a hard maximum lifetime and revoke on disconnect/exit as reliably supported; do not assume cached system authorisation is always revocable by the application.

## Requirements

- AUTH-01 — Native Linux Polkit authentication; no custom password entry.
- AUTH-02 — Authenticate only when administrator privileges are actually required.
- AUTH-03 — Reuse authorised sessions for supported privileged maintenance.
- AUTH-04 — Route privileged requests through a single restricted maintenance service.
- AUTH-05 — Never store, log, transmit or cache the Linux password.
- AUTH-06 — Never run the Flutter app as root.
- AUTH-07 — Restrict elevated operations to supported commands and validated arguments.
- AUTH-08 — Display admin-session state in Maintain/status area.
- AUTH-09 — Manual lock/revocation of the app's session.
- AUTH-10 — Expire session after inactivity, exit or applicable security events.
- AUTH-11 — Normal scanning, organisation and user-level maintenance remain password-free.
- AUTH-12 — Group related operations into a reviewed maintenance plan.
- AUTH-13 — Obtain fresh authorisation for requests outside approved scope.
- AUTH-14 — Gracefully handle expired/cancelled/denied authorisation or missing agent.

## Security architecture (proposed)

    Unprivileged UI/CLI -> typed maintenance request + reviewed plan
      -> restricted system helper / D-Bus service
      -> native Polkit authority validates caller/authorisation
      -> validated native package-manager operation
      -> redacted progress/results -> UI

- Root-owned, separately installed and reviewed helper; no arbitrary command execution, shell strings, untrusted executable paths, arbitrary environment/PATH, arbitrary scripts or arbitrary file-write endpoints. Use narrowly scoped operation identifiers and validate typed parameters against supported package operations. Resolve trusted tools and restrict environment.
- Check the real calling peer's identity on each request; do not trust supplied UID, PID, session flags or client-side “authenticated” state. Bind any helper-side grant to verified caller/session, approved scope and bounded lifetime. Prevent replay, use-after-revoke and cross-user reuse; fail closed on uncertainty.
- Use supported native Polkit authorisation and distro policy; investigate whether a retained authorisation, one approved batch or a bounded helper session is appropriate. Do not assume Polkit caches approval across different actions. Do not broaden allowable actions just to avoid a new prompt.
- Require user approval of maintenance plan and consequences separately from authentication. Material scope changes and new higher-risk actions require fresh approval and authorisation as applicable. Prevent background Auto Care from extending or silently acquiring privileged sessions.
- Revoke Storium helper grants on manual lock, expiry, screen lock and client disconnect/exit; document system-side cached policy limitations. Already executing package-manager operations must stop only at safe boundaries; report progress and outcome. Do not kill a package manager arbitrarily.
- Never change sudoers to NOPASSWD or install unrestricted privilege rules; never cache passwords, pipe passwords to sudo, maintain an unrestricted root shell or elevate scans/previews/file organisation.
- Package manager native locks, dependency previews, available-space checks, native error handling, and reboot notifications must remain intact. Root-owned helper and its policy must be installed and upgraded safely via supported package installation.
- On unsupported distribution, missing authentication agent, denial, cancellation or failure, degrade safely to per-operation native authorisation or skip; normal unprivileged functionality remains available.

## Acceptance

Within a supported approved session/batch, test multiple in-scope maintenance operations with a single native authentication event where policy permits; verify no privilege prompt for ordinary user operations. Test timeout, lock, session exit, scope changes, invalid arguments, spoofed caller, cross-user requests, agent absence, cancellation and package errors. Verify secrets never enter app logs/database/environment and no unrestricted privileged endpoint exists. See [Testing](V3_TESTING.md).

One password for the entire lifetime of Storium is not promised. Linux policies, distinct operation authorisations, expired sessions or separately required approvals can legitimately cause another prompt. Security review is a release gate; exact Polkit policy and implementation are not verified by this documentation.
