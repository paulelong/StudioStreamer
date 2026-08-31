# Guest Listening Test Signal Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build an end-to-end proof of concept where a guest scans a QR
code, joins the guest Wi-Fi, opens a listening page, presses play, and
hears a looped synthetic welcome message — validating the full Guest
Listening Mode flow before any real audio/video routing exists.

**Architecture:** Piper TTS generates a one-time welcome clip on
`studiostreamer`. An `ffmpeg` source client loops it into an Icecast2
mountpoint (`/welcome.mp3`) as a `systemd --user` service (matching the
existing `xvfb`/`x11vnc`/`obs` pattern). `nginx` serves a static
`listen.html` (tap-to-play `<audio>` element) on port 80. The ASUS router's
Guest Network + Captive Portal feature gets guests to `listen.html`
automatically, with an independent fallback QR code as backup, and a
firewall rule permits the guest subnet to reach only ports 80/8000 on
`studiostreamer`.

**Tech Stack:** Piper (offline TTS), ffmpeg, Icecast2, nginx, qrencode,
systemd --user services, Ubuntu 26.04 (`studiostreamer`, 192.168.50.54).

**Spec:** `docs/superpowers/specs/2026-08-31-guest-listening-test-signal-design.md`

## Global Constraints

- Welcome line, verbatim: `Welcome to Paulys Hotel and Streaming Service`
- Icecast mountpoint: `/welcome.mp3` (port 8000)
- Host: `studiostreamer` (192.168.50.54), SSH alias already configured —
  see `docs/network/ssh-remote-access.md`
- Encode: `libmp3lame`, `128k`, `content_type audio/mpeg`
- Long-running host processes follow the existing `systemd --user` +
  `Restart=always` pattern from `docs/network/headless-obs-setup.md`
  (`xvfb`/`x11vnc`/`obs`), not system-level units, except Icecast2/nginx
  themselves which use their distro-packaged system units.
- `listen.html`: explicit tap-to-play button, no autoplay (spec §6.1 "user
  presses play"; most mobile browsers block autoplay anyway)
- Guest network access to `studiostreamer` must be scoped to ports 80 and
  8000 only from the guest subnet — never general LAN access
- Secrets (Icecast source/admin passwords) live only on the host
  filesystem, never committed to this repo — same precedent as the VNC
  password in `docs/network/headless-obs-setup.md`
- Out of scope for this pass: public/internet streaming, real studio
  audio, video

---

## Task 0: Scoped NOPASSWD sudo for automation (prerequisite, manual)

**Files:** none (host-only sudoers change)

**Interfaces:** none — this only unblocks later tasks' automated `ssh
studiostreamer sudo ...` calls.

Paul chose to set up scoped NOPASSWD sudo up front so the rest of this
plan can run end-to-end via SSH without interactive password prompts per
step.

- [ ] **Step 1: Add a scoped sudoers drop-in on studiostreamer**

Run this yourself (type `!` then the command below in the Claude Code
prompt, so you can supply your password interactively):

```bash
! ssh -t studiostreamer "echo 'paul ALL=(root) NOPASSWD: /usr/bin/apt-get, /usr/bin/apt, /usr/bin/systemctl, /usr/sbin/ufw, /usr/bin/tee, /usr/bin/cp, /usr/bin/mv, /usr/bin/rm, /usr/bin/ln, /usr/bin/sed, /usr/bin/grep, /usr/bin/chown, /usr/sbin/nginx, /usr/bin/loginctl, /usr/bin/debconf-set-selections' | sudo tee /etc/sudoers.d/paul-automation && sudo chmod 0440 /etc/sudoers.d/paul-automation && sudo visudo -c"
```

Expected: `sudo visudo -c` prints `.../sudoers.d/paul-automation: parsed OK` (and no `parse error` for the main file).

- [ ] **Step 2: Verify NOPASSWD works from a non-interactive session**

```bash
ssh studiostreamer "sudo -n systemctl is-active ssh"
```

Expected: `active`, with no password prompt and no `sudo: a password is required` error.

---

## Task 1: Welcome audio generation (Piper TTS)

**Files:**
- Create: `scripts/generate-welcome-audio.sh`

**Interfaces:**
- Produces: `~/guest-listening/loop_unit.wav` on `studiostreamer` — the
  file Task 3's ffmpeg source client streams. 22050 Hz mono (Piper
  `en_US-lessac-medium` default), welcome line + 2s silence appended.

- [ ] **Step 1: Write the generation script**

```bash
#!/usr/bin/env bash
set -euo pipefail

VOICE_DIR="$HOME/piper-voices"
VOICE_MODEL="$VOICE_DIR/en_US-lessac-medium.onnx"
OUT_DIR="$HOME/guest-listening"
TEXT="Welcome to Paulys Hotel and Streaming Service"

mkdir -p "$VOICE_DIR" "$OUT_DIR"

if [ ! -f "$VOICE_MODEL" ]; then
  curl -sSL -o "$VOICE_MODEL" \
    "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx"
  curl -sSL -o "$VOICE_MODEL.json" \
    "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx.json"
fi

echo "$TEXT" | piper --model "$VOICE_MODEL" --output_file "$OUT_DIR/welcome.wav"

ffmpeg -y -i "$OUT_DIR/welcome.wav" \
  -f lavfi -t 2 -i anullsrc=r=22050:cl=mono \
  -filter_complex "[0:a][1:a]concat=n=2:v=0:a=1[out]" -map "[out]" \
  "$OUT_DIR/loop_unit.wav"

echo "Generated $OUT_DIR/loop_unit.wav"
```

- [ ] **Step 2: Commit the script**

```bash
chmod +x scripts/generate-welcome-audio.sh
git add scripts/generate-welcome-audio.sh
git commit -m "Add Piper TTS welcome-audio generation script"
```

- [ ] **Step 3: Install Piper + ffmpeg on studiostreamer and run it**

```bash
ssh studiostreamer "sudo apt-get update && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y pipx ffmpeg && pipx ensurepath && pipx install piper-tts"
scp scripts/generate-welcome-audio.sh studiostreamer:~/generate-welcome-audio.sh
ssh studiostreamer "chmod +x ~/generate-welcome-audio.sh && ~/.local/bin/piper --version || true; PATH=\$HOME/.local/bin:\$PATH ~/generate-welcome-audio.sh"
```

- [ ] **Step 4: Verify the output**

```bash
ssh studiostreamer "ffprobe -v error -show_entries format=duration,sample_rate -of default=noprint_wrappers=1 ~/guest-listening/loop_unit.wav"
```

Expected: duration noticeably longer than the spoken line alone (welcome
clip + 2s silence), sample_rate 22050 or similar — no error.

- [ ] **Step 5: Listen-check (manual, spec Testing Plan step 1)**

```bash
scp studiostreamer:~/guest-listening/loop_unit.wav "$env:TEMP\loop_unit.wav"
```

Play the file on Windows and confirm the line is clear and correctly
pronounced ("Paulys Hotel and Streaming Service"). If Piper mispronounces
it, adjust the text (e.g. spell out "Paulys" phonetically) and re-run
Step 3.

---

## Task 2: Icecast2 install and configuration

**Files:** none in repo — Icecast2 config is edited in place on the host
(`/etc/icecast2/icecast.xml`); passwords are a host-only secret per Global
Constraints.

**Interfaces:**
- Consumes: nothing from Task 1.
- Produces: Icecast2 listening on `localhost:8000`, source password and
  admin password randomly generated and known only on-host. Task 3 reads
  the source password directly from `/etc/icecast2/icecast.xml` on the
  host when building its systemd unit — it is never typed into this
  session or committed.

- [ ] **Step 1: Install Icecast2 without the interactive debconf prompt**

```bash
ssh studiostreamer "echo 'icecast2 icecast2/icecast-setup boolean false' | sudo debconf-set-selections && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y icecast2"
```

- [ ] **Step 2: Generate and apply random passwords + hostname on-host**

```bash
ssh studiostreamer "
SRC_PW=\$(openssl rand -base64 18)
ADM_PW=\$(openssl rand -base64 18)
REL_PW=\$(openssl rand -base64 18)
sudo cp /etc/icecast2/icecast.xml /etc/icecast2/icecast.xml.orig
sudo sed -i \"s#<source-password>.*</source-password>#<source-password>\$SRC_PW</source-password>#\" /etc/icecast2/icecast.xml
sudo sed -i \"s#<admin-password>.*</admin-password>#<admin-password>\$ADM_PW</admin-password>#\" /etc/icecast2/icecast.xml
sudo sed -i \"s#<relay-password>.*</relay-password>#<relay-password>\$REL_PW</relay-password>#\" /etc/icecast2/icecast.xml
sudo sed -i \"s#<hostname>.*</hostname>#<hostname>studiostreamer</hostname>#\" /etc/icecast2/icecast.xml
echo 'Passwords set (not displayed) — source password is in /etc/icecast2/icecast.xml on this host only.'
"
```

- [ ] **Step 3: Enable and start the service**

```bash
ssh studiostreamer "sudo systemctl enable --now icecast2 && sudo systemctl restart icecast2"
```

- [ ] **Step 4: Verify**

```bash
ssh studiostreamer "sudo systemctl is-active icecast2 && curl -s http://localhost:8000/status-json.xsl"
```

Expected: `active`, and JSON with an empty/absent `source` list (no
mountpoint yet — that comes from Task 3).

---

## Task 3: ffmpeg source client (systemd --user service)

**Files:**
- Create: `config/systemd/icecast-source.service.template`

**Interfaces:**
- Consumes: `~/guest-listening/loop_unit.wav` (Task 1), Icecast source
  password from `/etc/icecast2/icecast.xml` (Task 2, read on-host only).
- Produces: live stream at `http://studiostreamer:8000/welcome.mp3`,
  consumed by `listen.html` in Task 4.

- [ ] **Step 1: Write the unit template (password left as a placeholder — never committed with a real value)**

```ini
[Unit]
Description=ffmpeg source client streaming welcome loop to Icecast
After=network-online.target

[Service]
ExecStart=/usr/bin/ffmpeg -re -stream_loop -1 -i %h/guest-listening/loop_unit.wav -codec:a libmp3lame -b:a 128k -content_type audio/mpeg icecast://source:__ICECAST_SOURCE_PASSWORD__@localhost:8000/welcome.mp3
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
```

- [ ] **Step 2: Commit the template**

```bash
git add config/systemd/icecast-source.service.template
git commit -m "Add ffmpeg-to-Icecast source-client systemd unit template"
```

- [ ] **Step 3: Deploy it on-host with the real password substituted in-place**

```bash
scp config/systemd/icecast-source.service.template studiostreamer:~/.config/systemd/user/icecast-source.service
ssh studiostreamer "
SRC_PW=\$(sudo grep -oP '(?<=<source-password>).*?(?=</source-password>)' /etc/icecast2/icecast.xml)
sed -i \"s#__ICECAST_SOURCE_PASSWORD__#\$SRC_PW#\" ~/.config/systemd/user/icecast-source.service
sudo loginctl enable-linger paul
systemctl --user daemon-reload
systemctl --user enable --now icecast-source.service
"
```

(`loginctl enable-linger paul` is idempotent — it was already enabled
during the headless-OBS setup, but re-running it is harmless.)

- [ ] **Step 4: Verify the mount is live**

```bash
ssh studiostreamer "systemctl --user is-active icecast-source && curl -s http://localhost:8000/status-json.xsl"
```

Expected: `active`, and the JSON now shows a `source` entry for
`/welcome.mp3` with `listenurl` and `server_type: audio/mpeg`.

- [ ] **Step 5: Listen-check from the normal LAN (spec Testing Plan step 2)**

From a browser or VLC on the Windows workstation (same LAN, not guest
network yet), open `http://studiostreamer:8000/welcome.mp3` and confirm
audio plays and loops.

- [ ] **Step 6: Kill-and-restart resilience check**

```bash
ssh studiostreamer "systemctl --user kill icecast-source && sleep 6 && systemctl --user is-active icecast-source"
```

Expected: `active` — confirms `Restart=always` self-heals per the spec's
Error Handling section.

---

## Task 4: Listening web page + nginx

**Files:**
- Create: `web/listen.html`
- Create: `config/nginx/listen-site.conf`

**Interfaces:**
- Consumes: the stream URL `http://studiostreamer:8000/welcome.mp3` from
  Task 3, hardcoded into `listen.html`'s `<audio src>`.
- Produces: `http://studiostreamer/listen.html` (and any other path on
  port 80, via `try_files` fallback) — the URL Task 5's fallback QR code
  encodes, and the URL Task 6's captive portal redirects to.

- [ ] **Step 1: Write listen.html**

```html
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Listen</title>
<style>
  html,body{height:100%;margin:0;display:flex;align-items:center;justify-content:center;background:#111;font-family:system-ui,sans-serif;}
  button{font-size:8vw;padding:1em 1.5em;border-radius:1em;border:none;background:#2e7d32;color:#fff;}
  button:active{background:#1b5e20;}
  p{color:#eee;position:fixed;bottom:2em;font-size:4vw;}
</style>
</head>
<body>
<button id="playBtn">&#9654; Press Play</button>
<p id="status"></p>
<audio id="player" src="http://studiostreamer:8000/welcome.mp3" preload="none"></audio>
<script>
  var btn = document.getElementById('playBtn');
  var player = document.getElementById('player');
  var status = document.getElementById('status');
  btn.addEventListener('click', function () {
    player.play().then(function () {
      status.textContent = 'Playing...';
      btn.textContent = '⏸ Playing';
    }).catch(function (err) {
      status.textContent = 'Could not play: ' + err.message;
    });
  });
</script>
</body>
</html>
```

- [ ] **Step 2: Write the nginx site config**

```nginx
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root /var/www/html;
    index listen.html;

    location / {
        try_files /listen.html =404;
    }
}
```

- [ ] **Step 3: Commit both files**

```bash
git add web/listen.html config/nginx/listen-site.conf
git commit -m "Add guest listening page and nginx site config"
```

- [ ] **Step 4: Install nginx and deploy**

```bash
ssh studiostreamer "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nginx"
scp web/listen.html studiostreamer:~/listen.html
scp config/nginx/listen-site.conf studiostreamer:~/listen-site.conf
ssh studiostreamer "
sudo cp ~/listen.html /var/www/html/listen.html
sudo cp ~/listen-site.conf /etc/nginx/sites-available/listen
sudo ln -sf /etc/nginx/sites-available/listen /etc/nginx/sites-enabled/listen
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl reload nginx
"
```

- [ ] **Step 5: Verify (spec Testing Plan step 3)**

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://studiostreamer/listen.html
curl -s -o /dev/null -w "%{http_code}\n" http://studiostreamer/anything-else
```

Expected: both `200` (the second confirms the `try_files` catch-all,
needed for captive-portal-style redirects that may hit an arbitrary
path). Then open `http://studiostreamer/listen.html` from a phone already
on the normal Wi-Fi, press Play, confirm audio plays.

---

## Task 5: Fallback QR code

**Files:**
- Create: `scripts/generate-fallback-qr.sh`

**Interfaces:**
- Consumes: the `listen.html` URL from Task 4.
- Produces: `~/guest-listening/fallback-qr.png` on the host, scp'd to
  Windows for printing/display. Independent of the router-generated
  Wi-Fi-join QR from Task 6.

- [ ] **Step 1: Write the script**

```bash
#!/usr/bin/env bash
set -euo pipefail
URL="${1:-http://studiostreamer/listen.html}"
OUT="${2:-$HOME/guest-listening/fallback-qr.png}"
mkdir -p "$(dirname "$OUT")"
qrencode -o "$OUT" -s 10 "$URL"
echo "QR written to $OUT"
```

- [ ] **Step 2: Commit it**

```bash
chmod +x scripts/generate-fallback-qr.sh
git add scripts/generate-fallback-qr.sh
git commit -m "Add fallback QR code generation script"
```

- [ ] **Step 3: Install qrencode and generate the QR**

```bash
ssh studiostreamer "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y qrencode"
scp scripts/generate-fallback-qr.sh studiostreamer:~/generate-fallback-qr.sh
ssh studiostreamer "chmod +x ~/generate-fallback-qr.sh && ~/generate-fallback-qr.sh"
scp studiostreamer:~/guest-listening/fallback-qr.png "$env:TEMP\fallback-qr.png"
```

- [ ] **Step 4: Verify (manual)**

Open `fallback-qr.png` and scan it with a phone camera app while on the
normal Wi-Fi (or cellular) — confirm it opens `http://studiostreamer/listen.html`.
(A cellular-network phone won't be able to load the page since
`studiostreamer` isn't internet-reachable, but confirming the QR decodes
to the right URL is the point of this check; full reachability is tested
from the guest network in Task 6.)

---

## Task 6: Guest network, captive portal, and guest-subnet firewall access (manual — router admin UI)

**Files:** none in repo — router configuration lives in the ASUS admin
UI, not in this repository. This task ends with a `ufw` rule on
`studiostreamer`, which **is** scriptable, but only once the guest
subnet's actual CIDR is known from the router UI.

**Interfaces:**
- Consumes: `http://studiostreamer/listen.html` (Task 4) as the captive
  portal redirect target.
- Produces: a guest SSID with a Wi-Fi-join QR code (router-generated) and
  a working path from the guest subnet to `studiostreamer:80` and
  `:8000` only.

- [ ] **Step 1 (manual): Enable the ASUS Guest Network**

Log into the ASUS GT-AC5300 admin UI (typically `http://192.168.50.1` or
`http://router.asus.com`) → **Guest Network** → enable a guest SSID on
the desired band(s). Note the guest subnet it assigns (shown in the
Guest Network settings, typically something like `192.168.51.0/24` for
guest network 1 — confirm the actual value, don't assume).

- [ ] **Step 2 (manual): Configure the Captive Portal redirect**

Guest Network → **Captive Portal** → enable it → set the landing page
URL to `http://studiostreamer/listen.html` (use the IP,
`http://192.168.50.54/listen.html`, if the guest network can't resolve
the `studiostreamer` hostname — guest clients likely can't use the main
LAN's local DNS).

- [ ] **Step 3 (manual): Decide on intranet access**

In the same Guest Network settings, look for **Access Intranet**. If
enabling it is acceptable (it opens the whole main LAN to guest devices,
not just `studiostreamer`), it's the simplest fix. Given the spec's
explicit call for scoping to ports 80/8000 only (not general LAN access),
prefer leaving Access Intranet **off** and using the `ufw` rule in Step 4
instead.

- [ ] **Step 4: Add the scoped firewall rule on studiostreamer**

Substitute the actual guest subnet CIDR noted in Step 1:

```bash
ssh studiostreamer "sudo ufw allow from 192.168.51.0/24 to any port 80 proto tcp && sudo ufw allow from 192.168.51.0/24 to any port 8000 proto tcp && sudo ufw status verbose"
```

Expected: the two new rules appear in `ufw status verbose`, scoped to
the guest subnet only — not `Anywhere`.

- [ ] **Step 5: Test the primary flow (spec Testing Plan step 4, manual)**

On a phone: join the guest Wi-Fi via the router's Wi-Fi-join QR code.
Confirm the captive portal redirect fires and lands on `listen.html`
(iOS's sandboxed "Sign in to network" mini-browser is known to be
inconsistent here per the spec — note what actually happens). Press
Play, confirm audio plays.

- [ ] **Step 6: Test the fallback QR path (spec Testing Plan step 5, manual)**

While still on the guest Wi-Fi (captive portal already satisfied or
dismissed), scan the fallback QR from Task 5 and confirm it reaches
`listen.html` and plays audio, independent of the captive portal
redirect.

---

## Task 7: End-to-end verification and decision record

**Files:**
- Create: `docs/decisions/guest-listening-test-signal.md`

**Interfaces:** none — this task documents the completed build, following
the existing pattern in `docs/decisions/audio-ingest.md`.

- [ ] **Step 1: Re-run the full spec Testing Plan (steps 1-5) in order**

Confirm each of Task 1 Step 5, Task 3 Step 5, Task 4 Step 5, Task 6 Steps
5-6 still passes end-to-end in a single sitting (not just individually
during earlier tasks) — services can interact in ways that don't show up
testing them in isolation.

- [ ] **Step 2: Write the decision doc**

```markdown
# Decision: Guest listening test signal (local network)

**Status:** done and verified — see
[../superpowers/specs/2026-08-31-guest-listening-test-signal-design.md](../superpowers/specs/2026-08-31-guest-listening-test-signal-design.md)
for the full design.

## What was built

- Piper TTS (`en_US-lessac-medium`) generates the welcome line on
  `studiostreamer`; loop unit at `~/guest-listening/loop_unit.wav`
  (`scripts/generate-welcome-audio.sh`).
- Icecast2 (distro package, system service) serves `/welcome.mp3` on
  port 8000. Source/admin passwords are host-only — see
  `/etc/icecast2/icecast.xml` on `studiostreamer`, not in this repo.
- `ffmpeg` source client loops the file into Icecast as a
  `systemd --user` service (`~/.config/systemd/user/icecast-source.service`
  on-host, deployed from `config/systemd/icecast-source.service.template`),
  `Restart=always`, verified to self-heal after a kill.
- `nginx` serves `web/listen.html` (tap-to-play) on port 80, catch-all
  `try_files` routing (`config/nginx/listen-site.conf`).
- ASUS Guest Network + Captive Portal redirects to `listen.html`;
  fallback QR (`scripts/generate-fallback-qr.sh`) encodes the URL
  directly.
- Guest subnet (`<fill in actual CIDR>`) has `ufw` access to
  `studiostreamer` ports 80 and 8000 only — not general LAN access.

## Verification

<fill in actual results of the Testing Plan re-run: what worked, what
didn't, any device-specific captive-portal quirks observed (spec flagged
iOS as a likely inconsistency point)>

## Open follow-ups (carried from the design spec)

- Local DNS/hostname for `studiostreamer` from the guest network.
- Whether the guest SSID should be its own VLAN/subnet rather than a
  firewall-scoped share of the main LAN subnet (spec §8).
- Public/internet streaming mode — deferred, separate future exercise.
- Static IP reservation for `studiostreamer` and disabling SSH password
  auth — still open per `docs/network/ssh-remote-access.md`.
```

Fill in the `<...>` placeholders with what actually happened during Step
1's re-test before committing.

- [ ] **Step 3: Commit**

```bash
git add docs/decisions/guest-listening-test-signal.md
git commit -m "Record guest listening test signal as done and verified"
```
