# Decision: Audio ingest for the streaming PC

**Status:** decided (plan of record) — maps to spec §14 open item "audio
interface routing method" and §5.1 (stream mix)

## Decision

The streaming PC (`studiostreamer`, see [../hardware/streaming-pc.md](../hardware/streaming-pc.md))
receives its stereo audio feed via a **Focusrite Scarlett 2i2 (4th Gen)**
connected directly over **USB**, fed a balanced line-level stereo mix into
analog inputs 1 (L) and 2 (R) from the PreSonus 16R's **Main L/R** outputs
(the control-room mix, not a separate stream mix — see the limitation in
[../architecture/audio-calibration.md](../architecture/audio-calibration.md)).

Capture is done **through PipeWire**, not raw ALSA: the
`icecast-source-studio` user unit
([../../config/systemd/icecast-source-studio.service.template](../../config/systemd/icecast-source-studio.service.template))
pipes `pw-record` from the 2i2's raw node `alsa_input.hw_Gen_0` into
ffmpeg → Icecast `/studio.mp3`.

## History

- **2026-11-30:** replaced the Scarlett 6i6 (no longer in use) with a
  Scarlett 2i2 4th Gen. The 2i2 was chosen over the Scarlett Solo because
  the Solo's two inputs are asymmetric (XLR mic-only + ¼" line/inst), which
  is a poor fit for a matched stereo line feed; the 2i2 has two identical
  combo inputs that accept balanced line level. (MOTU M2 was the other
  strong candidate.)

## Context

Other options considered and ruled out for this specific box:

- **Motherboard onboard optical ("lightpipe") between the two PCs** — dead
  end on both ends: the streaming PC's onboard codec (Realtek ALC897) is
  optical-**output**-only with no digital input at all, and the production
  PC's DAW mix renders through its audio interface's driver, not through
  Windows' onboard sound device, so nothing would even reach that port.
- **PreSonus 16R over USB or AVB** and **RME 12Mic over USB, ADAT, or
  MADI** — both are more capable (16 and 12 discrete channels
  respectively) and both are already committed elsewhere in the studio's
  signal chain: the 12Mic feeds the DAW via AVB through an RME Digiface
  AVB, and the 16R is on the same AVB network. Either could in principle
  also feed the streaming PC (16R supports independently-routed
  simultaneous USB + AVB output), but that's more setup than needed.
- **AVB into the Linux streaming PC directly** — ruled out generally: no
  practical Linux driver support for RME's or PreSonus's AVB stacks (both
  rely on proprietary Windows/Mac drivers). Not pursued for this or any
  other interface.

## Notes / gotchas (verified 2026-11-30)

- **MSD mode must be off.** The 2i2 4th Gen ships in "MSD" (mass-storage)
  mode; while on, the Linux driver exposes only the `MSD Mode` control and
  all inputs read as exact digital silence (`-inf`). Fixed with
  `amixer -c <card> sset "MSD Mode" off` followed by a USB unplug/replug.
- **The capturing user must be in the `audio` group** (`/dev/snd/*` is
  `root:audio 0660`; SSH sessions get no logind seat ACLs).
- **Why PipeWire, not `hw:X,Y`:** once the user has audio access, the
  user's PipeWire session opens the 2i2 itself, so a direct ALSA open from
  ffmpeg fails with "Device or resource busy". Going through PipeWire also
  lets OBS share the interface.
- **Why `pw-record` piped to ffmpeg, not ffmpeg `-f pulse`:** the raw node
  is 4 channels with unlabelled `AUX0–3` positions, which ffmpeg's pulse
  input refuses ("Exec format error"). WirePlumber also exposes per-input
  mono `Mic1`/`Mic2` sources, but capturing L and R as two separate streams
  risks inter-channel timing skew, so the single 4-channel node is used.
- **Channel map of `alsa_input.hw_Gen_0`:** AUX0 = input 1, AUX1 = input 2;
  AUX2–3 read silent and are dropped.
- The unit refuses to start (ExecStartPre `pw-dump` check) if the 2i2 node
  is absent, so it never silently streams the default source instead.
- **Levels:** first test signal peaked around −25 to −31 dBFS — too low for
  a finished mix. Target peaks around −12 to −6 dBFS via the 2i2's gain
  knobs or the production-side send level.
- Video ingest (camera/switcher) is a separate, still-open decision —
  leaning toward NDI over Ethernet per spec §4.3, not yet finalized.
