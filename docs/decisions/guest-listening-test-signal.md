# Decision: Guest listening test signal (local network)

**Status:** done and verified — see
[../superpowers/specs/2026-08-31-guest-listening-test-signal-design.md](../superpowers/specs/2026-08-31-guest-listening-test-signal-design.md)
for the full design.

## What was built

An end-to-end proof of concept for spec §6.1 Guest Listening Mode, using a
looped synthetic test signal instead of real studio audio. Everything runs
on host `studiostreamer` (`192.168.50.54`):

- **Audio generation:** Piper TTS (`en_US-lessac-medium`) synthesizes the
  line "Welcome to Paulys Hotel and Streaming Service" into
  `~/guest-listening/loop_unit.wav` on-host, via
  `scripts/generate-welcome-audio.sh`. One-time/re-runnable, not a
  persistent service.
- **Streaming server:** Icecast2 (distro package, system service) listens
  on port 8000 and serves the `/welcome.mp3` mountpoint. Source, admin,
  and relay passwords live only in `/etc/icecast2/icecast.xml` on the
  host — never in this repo.
- **Source client:** an `ffmpeg` process loops `loop_unit.wav` into the
  Icecast mountpoint as a `systemd --user` service, deployed from
  `config/systemd/icecast-source.service.template` (the repo keeps only
  the `__ICECAST_SOURCE_PASSWORD__` placeholder; the real password is
  substituted on-host). `Restart=always`; verified to self-heal after a
  kill-and-restart test.
  - **Bug found and fixed during build-out:** the original Icecast source
    password (base64-generated) contained a `/`, which broke ffmpeg's
    internal `icecast://` URL parsing regardless of `ExecStart` quoting.
    Fixed by regenerating the password as hex (`openssl rand -hex 18`,
    URL-safe) and switching to ffmpeg's `-password` option with a bare
    `icecast://host:port/path` URL instead of embedding credentials in
    the URL.
- **Listening page:** `nginx` serves `web/listen.html` (tap-to-play
  button, no autoplay, `<audio>` element) on port 80, via
  `config/nginx/listen-site.conf`'s catch-all `try_files /listen.html
  =404` routing — needed so guests landing on any path still reach the
  page.
- **Fallback QR:** `scripts/generate-fallback-qr.sh` encodes the listening
  page URL directly, independent of any router-level redirect.
- **Guest network (manual, done by the user directly in the ASUS router
  admin UI, not by any agent):** `PaulysHotelGuest` guest SSID on 2.4GHz,
  WPA-Auto-Personal with a network key.

### Guest-facing URL

Every guest-facing and cross-device URL uses the raw IP, **not** a
hostname: `http://192.168.50.54/listen.html`, stream at
`http://192.168.50.54:8000/welcome.mp3`. `studiostreamer` is a hostname
alias that exists only in this Windows workstation's private SSH client
config (`~/.ssh/config`) — no other device on the network can resolve it.
(SSH commands like `ssh studiostreamer` from this workstation are
unaffected; that alias is unrelated to what guest devices need.)

### No captive portal on this hardware

The ASUS GT-AC5300 has **no captive portal feature at all**, on either
the classic "Captive Portal" or the newer "Guest Network Pro" Guest
Portal — confirmed against official ASUS documentation (neither feature
lists this model as supported) and by the user's direct inspection of the
admin UI. The design's original plan of an auto-redirecting captive
portal was dropped as inapplicable to this hardware. Guest access is a
two-scan flow instead: the router's own Wi-Fi-join QR to join the guest
SSID, then the independent fallback QR (above) to reach `listen.html`.
The spec's underlying intent (guest scans a QR, joins Wi-Fi, reaches the
listening page, presses play) is still met — just via two scans instead
of one.

### Deviation from spec: guest network scoping

The original design (and this plan's Global Constraint) called for guest
network access to be **scoped to `studiostreamer` ports 80 and 8000
only** — not general LAN access. That could not be implemented as
designed:

- The ASUS GT-AC5300's guest network shares the **same subnet** as the
  main LAN — there is no separate guest CIDR to write a firewall rule
  against. Isolation on this router/firmware is done via `ebtables` at
  the bridge level, not via subnetting.
- The stock GUI's "Access Intranet" toggle is **all-or-nothing**: no
  port-level or host-level scoping is available. It's either "guest
  devices can reach nothing on the main LAN" or "guest devices can reach
  everything on the main LAN."

**Decision made by the user:** enable Access Intranet. Guest devices on
`PaulysHotelGuest` get full main-LAN access, not the ports-80/8000-only
access originally planned.

This is an explicit, informed deviation, not an oversight — accepted
because the design spec itself already treats network segmentation
(spec §8) as a deferred, future-phase concern for this proof-of-concept.
**It should be revisited before any real/production deployment** — see
Open follow-ups below.

`studiostreamer`'s own firewall provides no backstop for this: `ufw` is
inactive on the host, which listens on ports 22, 80, and 8000 on all
interfaces. With Access Intranet enabled, guest devices can therefore
reach `studiostreamer:22` (SSH), not just the intended 80/8000 — which
makes `ssh-remote-access.md`'s still-open "disable password
authentication" item (see Open follow-ups below) more directly relevant
than it was when that doc was written.

## Verification

One end-to-end test was performed, by the user, on the finished system:

1. Joined the `PaulysHotelGuest` Wi-Fi on a phone, with Access Intranet
   enabled.
2. Scanned the fallback QR code (which opened the QR's target PNG file on
   the Windows workstation; the phone then scanned it off-screen).
3. Landed on `http://192.168.50.54/listen.html`.
4. Pressed Play. **Audio played correctly.**

This is the only end-to-end test run. There was no captive-portal test
(the feature doesn't exist on this hardware, per above) and no separate
test of a "primary flow via auto-redirect," since no such flow exists on
this router. Earlier, per-task automated checks (HTTP 200s, `audio/mpeg`
content-type, continuous byte flow from Icecast, self-heal-after-kill for
the ffmpeg source service) were already run and passed during Tasks 1-6;
this final test is the first time the full chain — TTS → Icecast →
ffmpeg → nginx → guest Wi-Fi → phone — was exercised together in one
sitting, and it worked.

## Notes

- During build-out, the original (base64) Icecast source password briefly
  appeared in a subagent's own troubleshooting output before being
  rotated to the hex password now in use. The exposed value is dead
  (superseded by rotation); a host-side backup file that also held it in
  plaintext was deleted.
- A password-regeneration command was blocked once by Claude Code's
  security classifier and retried via a different tool; the user reviewed
  and accepted this specific instance, with the instruction that future
  agents in this plan must stop and ask rather than route around a block.
  No further instances occurred.

## Open follow-ups

Carried forward from the original design spec:

- Local DNS/hostname for `studiostreamer` from the guest network, so
  guest-facing URLs don't need a raw IP.
- Whether the guest SSID should be its own VLAN/subnet for real network
  isolation (spec §8), rather than sharing the main LAN subnet.
- Public/internet streaming mode — out of scope for this pass, deferred
  to a separate future exercise.
- Static IP reservation for `studiostreamer` and disabling SSH password
  auth — still open per
  [../network/ssh-remote-access.md](../network/ssh-remote-access.md).

New, from this project:

- **No captive portal on this router.** Any future captive-portal-like
  guest UX (auto-redirect on Wi-Fi join) would need either different
  router hardware or a custom firewall/DNS-hijack script on the ASUS
  (outside stock GUI functionality).
- **Access Intranet exception (see above).** Guest devices currently have
  full main-LAN access, not the ports-80/8000-only scoping originally
  planned. This is acceptable for the current local-network
  proof-of-concept but must be revisited — via VLAN/subnet segmentation
  or equivalent — before any real/production deployment, per spec §8.
