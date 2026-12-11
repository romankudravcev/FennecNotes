# Audio test protocol

Goal: recordings that show exactly where the echo comes from and how playback sounds on
your Mac, so the processing (echo removal, leveling, encoding) can be rebuilt and tuned on
real data instead of guesses.

Every take goes through the normal recording pipeline. With the test tools on, FennecNotes
also keeps everything a developer needs, in one folder per take:

| File | What it is |
| --- | --- |
| `raw/mic.flac` | the microphone exactly as recorded (before leveling, alignment, ducking) |
| `raw/system.flac` | the sound of "the others" exactly as recorded |
| `playback/mic.m4a`, `playback/system.m4a` | what the player in the app actually plays |
| `transcript.json` | transcript before and after the echo filter |
| `meta.json` | devices (name, built-in/Bluetooth, sample rate, volume), offsets, mic gain, device switches |
| `notes.txt` | **you write this one**: what you heard (see step 5) |

## 1. Preparation (once)

1. Build this branch (`xcodegen generate`, ⌘R).
2. Open **Fenster › Diagnose** (or *Einstellungen › Transkription › Diagnose-Fenster öffnen*).
   The **Audio-Test** box is at the top left.
3. Choose the voice of "the others": a **conversational podcast with at least two voices**, in
   the language your meetings are in. Download one episode as a file and open it in **QuickTime
   Player** or the **Music** app, so every take uses the same audio. Use the same starting point
   each time (for example 05:00).
   (A browser also works: then pick `com.apple.WebKit.GPU` for Safari, or the browser itself.)
4. Quiet room, Mac in its usual spot on the desk, you in your usual meeting position.
   Turn on a Focus mode so no notification sounds play.
5. Start the podcast once, so its process shows up in *Ton der anderen* with 🔊. Select it.
   Pause the podcast again.

## 2. The script for every take (about 2:40)

Follow the timer in the overlay. Being a few seconds off doesn't matter; the analysis finds
the sections from the audio.

| Time | Podcast | You |
| --- | --- | --- |
| 0:00–0:10 | paused | silent (room noise) |
| 0:10–0:45 | **playing** | silent (echo only) |
| 0:45–1:15 | paused | read **text A** in your normal meeting voice (your voice only) |
| 1:15–1:55 | **playing** | read **text B** at the same time (both talking) |
| 1:55–2:25 | **playing** | short reactions every few seconds: "ja", "genau", "mhm", "okay", plus one short question |
| 2:25–2:35 | paused | silent, then **clap once** loudly |
| 2:35 | | press **Stopp** |

**Text A**

> Kurzer Stand von meiner Seite: Das Release für Version 2.4 verschiebt sich auf Donnerstag,
> den 14. März, weil die Tests auf den älteren Macs noch nicht durch sind. Sabine kümmert sich
> um die Freigabe, Jonas schreibt bis Mittwoch die Release Notes. Offen ist noch, ob wir die
> Exportfunktion schon mitliefern oder erst im April. Ich würde vorschlagen, dass wir das morgen
> um halb zehn kurz entscheiden.

**Text B**

> Zum Budget: Wir liegen aktuell bei 82.500 Euro, geplant waren 90.000. Die größte Abweichung
> kommt von den Serverkosten, die im Februar um etwa zwölf Prozent gestiegen sind. Ich habe mit
> dem Anbieter gesprochen, ab dem nächsten Quartal bekommen wir einen Rabatt. Wenn niemand
> etwas dagegen hat, nehme ich das als Aufgabe mit und schicke bis Freitag eine Zusammenfassung
> an alle.

## 3. The takes

Pick the scenario in *Szenario* before each take, so the folder is named after it.
Set the volume with the keyboard keys before you start; leave it during the take.

| Take | Output (what you hear) | Input (mic) | Volume | Why |
| --- | --- | --- | --- | --- |
| **S1** | AirPods | AirPods | comfortable | headset mode (low sample rate), no echo |
| **S2** | AirPods / any headphones | **MacBook mic** (*Systemeinstellungen › Ton › Eingang*) | comfortable | your clean voice in full quality, no echo; reference for everything else |
| **S3** | MacBook speakers | MacBook mic | about 50 % (8 of 16 steps) | the main problem case |
| **S4** | MacBook speakers | MacBook mic | about 80 % (13 of 16 steps) | loud echo |
| **S5** | external speakers / monitor speakers (skip if you have none) | MacBook mic or your usual mic | your usual level | longer, distorted echo path |
| **S6** | start like S3; at ~1:00 put the AirPods in, at ~2:00 take them out | as the system switches | as S3 | device switching mid-recording |
| **S7** | real Teams meeting without headphones, 3–5 min | MacBook mic | your usual level | the real thing: Teams' own processing, network voices |

For **S7** pick *Microsoft Teams (echtes Meeting)* as the source and talk naturally, including
interrupting each other. Only with someone who agrees to be recorded. Alternatively join the
same meeting from your phone in another room and have a second person talk there, or use
Teams' *Testanruf* (Settings › Devices › Make a test call) for a short version.

## 4. Optional: keep every real meeting

*Rohaufnahmen jeder Aufnahme behalten* keeps the same data for every normal recording. Useful
if a real meeting sounds bad; turn it off again afterwards (the raw tracks take space:
about 25 MB per minute).

## 5. After each take: listen and write `notes.txt`

Open the new meeting in FennecNotes, play it from the start (built-in speakers *and* once
with headphones) and write a few lines into `notes.txt` in the take's folder
(*Test-Ordner im Finder zeigen*):

```
Take: S3
Mic/speaker position: MacBook on desk, lid open, me ~60 cm away
Echo audible: yes, 0:12–0:40 faint, 1:20–1:50 strong (sounds like a second copy, ~0.2 s late)
My voice: slightly muffled, pumps during double talk
The others: fine / too quiet / too loud compared to me
Overall 1–5: 2
Anything else:
```

## 6. Sending the recordings

The repository is **public**: do not attach the recordings to a GitHub release or commit there.

Best: connect your Mac to the Claude session (Claude desktop app › Settings › Claude Code ›
Remote Control, add the FennecNotes folder). Claude then reads the take folders directly.

Otherwise: in the Finder select all take folders → *Komprimieren*, and upload the zip to a
**private** place Claude can reach (for example a private GitHub repository created for the
recordings, as a release asset).
