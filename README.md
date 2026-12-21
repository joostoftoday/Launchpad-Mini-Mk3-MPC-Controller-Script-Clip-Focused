# Launchpad Mini MK3 – Clip Launcher for MPC

Controller script **LP Mini MK3 Script** (`launchpadMiniClips`) for the **Novation Launchpad
Mini MK3** on Akai MPC (MPC SDK 1.0, MPC 3.11 or later). It turns the Launchpad into an 8×7 clip
launcher with scenes, a track mute row, transport controls, view switching and a step
sequencer mode.

## Layout

![Launchpad Mini MK3 button layout with this script](docs/launchpad-layout.svg)

- **Clip window (top 7 rows):** each column is a track, each row a clip slot. The window is
  outlined on the MPC screen with the label "LP MINI".
- **Mute row (bottom row):** track mute for the track above.
- **Right column:** scenes 1–7; at the bottom the **SHIFT** button (19, "Stop Solo Mute").
- **Top row:** window navigation, transport and the **USER/ARR** button (98).

"Hold SHIFT" always means: hold the bottom-right button (19).

## Button combinations

A pad counts as **held** after 0.4 s. A tap triggers on **release**.

### Clip pads

- **Tap:** select and launch the clip; clip and track name appear on the MPC display.
- **Hold:** select the clip (without launching it) and open it in **Grid View**.
- **Hold an empty slot:** create a new clip and open it in Grid View.
- **SHIFT + pad:** copy the clip into the next free slot below (same track).
- **Hold USER/ARR + pad:** select the clip and open the "Copy Clip To Arrangement" dialog.

### Mute row

- **Tap:** toggle mute for the track.
- **Hold:** stop the clips on this track.
- **SHIFT + pad:** select the track (focus) without muting it.

### Scene buttons (right column, 89–29)

- **Press:** launch the scene.
- **SHIFT + scene:** insert the currently playing clips as a new scene **at this position**; the
  pressed scene moves down one row.

### Top row

- **▲ ▼ ◀ ▶:** move the window by one row/track.
- **SHIFT + ▲ ▼ ◀ ▶:** move the window by a full page (7 rows / 8 tracks).
- **PLAY (Session):** toggle play/stop.
- **SHIFT + PLAY:** play from start.
- **STOP (Drums):** stop; when already stopped, return to the start.
- **SHIFT + STOP:** step mode on/off (see below).
- **REC (Keys):** record on/off.
- **Tap USER/ARR:** open the clip view; if it is already open, go to the main view.
- **SHIFT + USER/ARR:** switch between the arrange view and the clip matrix.

### Step mode (SHIFT + STOP)

The MPC opens its Step Sequencer and the Launchpad mirrors it; SHIFT + STOP again returns to the
clip matrix. The sequencer edits the selected track/clip, so select a clip first (hold its pad).

- **Top two rows:** steps 1–8 and 9–16 in the colours the MPC shows, including the playhead.
- **Tap a step:** set or clear the step (as on the MPC).
- **Hold a step:** the MPC holds that step as if your finger were on it. Meanwhile rows 3–7 turn
  into **8 faders for Q-Links 1–8** (5 levels each, bottom = 0 %, top = 100 %); press a pad to set
  that Q-Link. The display shows the parameter and its value.
- **Hold a step + ▲ ▼:** fine-tune the last Q-Link you set (±1).
- **◀ ▶:** previous / next 16 steps.
- **Rows 3–7** are off while no step is held. The mute row, scene buttons and transport work as
  usual.

Whether a Q-Link change applies only to the held step depends on the MPC's own Step Sequencer;
the script does exactly what your hands would do on the MPC.

On MPCs without step buttons (e.g. MPC One) the steps are read from and sent to the MPC's pads.

### SHIFT (bottom right, 19)

- **Tap** (without any other button): stop all clips.
- **Hold:** second functions as listed above.

## LEDs

- **Clip pads:** off = empty; clip colour = ready (brighter when selected); pulsing in clip
  colour = playing; blinking green = about to start/stop; red = recording.
- **Mute row:** track colour = track on; orange = muted; off = no track.
- **Scene buttons:** half brightness in scene colour; pulsing = playing; blinking green = about
  to start.
- **Arrows:** lit only if the window can move in that direction; orange while SHIFT is held.
- **PLAY** green = running · **REC** red = recording, blinking = armed.
- **SHIFT:** dim orange, bright orange while held.
- **STOP:** purple while step mode is on; ◀ ▶ are purple too.
- **Q-Link faders (step held):** cyan up to the current value, the last used Q-Link in orange.
- **USER/ARR:** dim cyan; bright while the clip or arrange view is open.

## Installation

1. Copy `launchpadMiniClips.ini` and `launchpadMiniClips.lua` to `MPC Documents/Devices/` and
   remove any older copies there. Via SSH, for example:
   `scp launchpadMiniClips.* root@<mpc>:"/media/acvs-content/MPC Documents/Devices/"`
2. On the MPC: **Preferences › Enhancements** → turn on *Unverified Controller Scripts* (if it
   was already on, turn it off and on again). Desktop: **Tools › Reload Controller Scripts**.
3. Plug in the Launchpad. No settings are needed on the Launchpad; the script switches it to
   Programmer mode itself. The display shows "LP Mini MK3 Script" and the script revision.

When the Launchpad is unplugged or the script is unloaded, the Launchpad returns to Live mode.

**If nothing happens:**
- **Port name:** it must match exactly (`/proc/asound/seq/clients`); on Mac/Windows add the
  local port name to `input=`/`output=`.
- **Enhancement:** *Unverified Controller Scripts* must be turned on.
- **Log:** `journalctl -u acvs -o cat --no-pager | grep launchpadMiniClips` shows the script's
  messages.

## Development

Bump `scriptRevision` in `launchpadMiniClips.lua` with every change; the revision appears on the
MPC display when the script loads. The script follows the official
[MPC SDK 1.0](https://github.com/inmusic-software/mpc-sdk) controller script API.
