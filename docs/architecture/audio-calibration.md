# Audio level calibration (studio feed)

Maps to spec §5.1 (stream mix) and §6.1 (Guest Listening Mode). Signal
path being calibrated, per
[../decisions/audio-ingest.md](../decisions/audio-ingest.md):

```
Studio One (Tone Generator / mix) → AVB 17/18 → PreSonus 16R input channels
  → 16R Main L/R outputs → Scarlett 2i2 4th Gen inputs 1 (L) / 2 (R)
  → USB → studiostreamer PipeWire (alsa_input.hw_Gen_0)
  → pw-record → ffmpeg → Icecast /studio.mp3 → guest phones (listen.html)
```

OBS is **not** in this path, so OBS meters say nothing about the guest
stream. Goal: a known level at each stage, no clipping, and program peaks of
−12 to −6 dBFS at the stream.

## Known limitation

The 2i2 is fed from the 16R's **Main L/R**, i.e. the control-room mix, not a
dedicated stream mix. Moving or muting the Main fader changes or kills the
guest stream, which conflicts with spec §5.1's preference for a separate
stream mix. Acceptable for now; a dedicated Aux pair (linked stereo) is the
likely follow-up.

## Before you start

- **16R (UC Surface):** the two channels sourced from AVB 17/18 must be
  unmuted, assigned to Main, faders up, panned (hard L / hard R, or center
  if one mono tone feeds both). Set the Main fader to unity (0 dB) for
  calibration and mute other channels (live mics) so only the tone is
  measured. The Main L/R meters should move before you check the 2i2.

- Disable limiters, compressors, loudness normalization and EQ on the
  stream bus; measure the path, not the processing.
- On the 2i2 (via the VNC GUI below): inputs set to **Line**, **Inst**, **Air**,
  **Autogain**, **48V** and **Direct Monitor** all off. **Link** on is fine
  for a matched stereo feed (both knobs move together).
- **MSD mode must be off**, otherwise inputs read exact silence (`-inf`):
  `amixer -c <card> sset "MSD Mode" off`, then replug the USB.

## Tools

### Focusrite GUI over VNC

Use `scripts/connect-obs.ps1` to open the headless desktop (see
[../network/headless-obs-setup.md](../network/headless-obs-setup.md)). The
2i2 control window (`alsa-scarlett-gui`) shows sync status (expect
Locked / 48 kHz), the gain knobs in dB, and, under **View**, the input level
meters. The 2i2 has no ring/halo meters visible through VNC; use these.

### `scripts/calibrate-levels.sh` (on studiostreamer, via SSH)

```
ssh studiostreamer
scripts/calibrate-levels.sh tone       # steady -18 dBFS 1 kHz sine
scripts/calibrate-levels.sh program    # real mix material
```

Records from the 2i2 node and from `http://localhost:8000/studio.mp3` and
prints PASS/FAIL per check: input peaks vs target, L/R match within 0.5 dB,
and (tone mode) stream within 1 dB of capture. Inputs 3/4 (AUX2–3) are
reported but unused.

## Procedure

1. **Reference tone.** In Studio One put the Tone Generator at 1 kHz,
   −18 dBFS, on the output feeding 2i2 inputs 1 and 2 (same tone both
   sides). Confirm the sending meter reads −18 dBFS.
2. **Set input gain.** In the VNC GUI watch the input meters and adjust the
   linked gain knobs until the tone reads about −18 dBFS.
3. **Tone check.** Run `calibrate-levels.sh tone`. Expect capture peak
   −19.5…−16.5 dBFS (RMS ≈ 3 dB below peak), L = R, stream within 1 dB of
   capture, AUX2–3 silent.
4. **Headroom check.** Raise the tone to −6 dBFS; confirm no clipping
   (nothing red in the GUI meters), then return to −18.
5. **Program level.** Play real program material (loudest section) and run
   `calibrate-levels.sh program`. Adjust the 2i2 gain, or the production-side
   send level, until peaks land at −12 to −6 dBFS. The first live test
   peaked −25 to −31 dBFS, too low.
6. **Listener check.** Open `listen.html` on a phone, play the tone, and
   listen for distortion or channel imbalance. Note the phone volume used.
7. **Record results** in the table below. Re-run the script after any change
   to the interface, cabling, Studio One output or stream chain.

## Results

| Date | 2i2 gain (L/R dB) | Capture peak in1 / in2 | Stream peak | Pass? | Notes |
|------|-------------------|------------------------|-------------|-------|-------|
| _(starting point: +14 / +14, Link on, all switches off — not yet calibrated)_ | | | | | |

## Optional: latency

Send a click or tone burst; record at the source and at the phone and
compare timestamps. Icecast + MP3 + browser buffering typically adds
several seconds, which is fine for Guest Listening Mode but matters for any
interactive (song-request) workflow in spec §6.4.
