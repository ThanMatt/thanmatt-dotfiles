#!/usr/bin/python3
# :: Post-recording editor -- the macOS "thumbnail -> trim" step that follows
# :: Cmd+Shift+5. wf-record.sh launches it on the finished file when a
# :: recording stops (REC_EDIT=0 turns that off; `wf-record.sh edit` reopens
# :: the latest one). Preview, trim, optionally lay a sound file over it, then:
# ::   Save      -- replace the recording in place (atomic rename)
# ::   Save As…  -- write a copy anywhere; the original stays put
# ::   Delete    -- throw the recording away
# ::   close/Esc -- keep the recording exactly as it was
# ::
# :: /usr/bin/python3 on purpose: the asdf shim's python has no `gi`, and this
# :: needs Fedora's python3-gobject.
# ::
# :: Playback is GStreamer playbin -> gtk4paintablesink, NOT Gtk.Video: Fedora's
# :: gtk4 ships without its gstreamer media backend here, so Gtk.MediaFile
# :: can't decode anything. The paintable sink (gst-plugins-rs) is installed.
# ::
# :: Export always re-encodes. Stream-copying a trim snaps to keyframes, and
# :: wf-recorder's keyframes are seconds apart, so a copy-trim lands
# :: visibly off the chosen frame. NVENC first (same reason as wf-record.sh),
# :: libx264 if that fails.
# ::
# :: Keys: Space play/pause, i / o set start / end at the playhead, Esc close.

import json
import os
import subprocess
import sys
import threading
from pathlib import Path

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("Gst", "1.0")
from gi.repository import Gdk, Gio, GLib, Gst, Gtk  # noqa: E402

APP_ID = "dotfiles.RecEdit"
DEFAULT_DIR = Path.home() / "Videos" / "Recordings"
STATE_FILE = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "rec-edit" / "last-dir"
MIN_LEN = 0.1

ENCODERS = [
    ["-c:v", "h264_nvenc", "-preset", "p5", "-cq", "23"],
    ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20"],
]


def probe(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path],
        capture_output=True, text=True, check=True,
    ).stdout
    info = json.loads(out)
    duration = float(info["format"].get("duration") or 0)
    has_audio = any(s.get("codec_type") == "audio" for s in info["streams"])
    return duration, has_audio


def fmt(t):
    t = max(t, 0)
    return f"{int(t // 60):02d}:{t % 60:04.1f}"


def notify(summary, body):
    subprocess.Popen(["notify-send", "-t", "3000", summary, body])


def copy_path(path):
    # :: Same convention as wf-record.sh: the path, not the bytes, on the clipboard.
    subprocess.run(["wl-copy"], input=str(path).encode())


def last_dir():
    try:
        d = Path(STATE_FILE.read_text().strip())
        if d.is_dir():
            return d
    except OSError:
        pass
    return DEFAULT_DIR


def remember_dir(d):
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(str(d))


class Editor(Gtk.ApplicationWindow):
    def __init__(self, app, path):
        super().__init__(application=app, title=f"Recording — {path.name}")
        self.set_default_size(980, 720)
        self.path = path
        self.duration, self.has_audio = probe(str(path))
        self.sound = None          # Path of the overlay sound, or None
        self.sound_playing = False
        self.playing = False
        self.busy = False

        # :: --- players ---------------------------------------------------
        self.video_sink = Gst.ElementFactory.make("gtk4paintablesink")
        self.player = Gst.ElementFactory.make("playbin")
        self.player.set_property("uri", path.resolve().as_uri())
        self.player.set_property("video-sink", self.video_sink)
        self.player.set_state(Gst.State.PAUSED)

        self.sound_player = Gst.ElementFactory.make("playbin")
        self.sound_player.set_property("video-sink", Gst.ElementFactory.make("fakesink"))

        # :: --- layout ----------------------------------------------------
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        for side in ("top", "bottom", "start", "end"):
            getattr(root, f"set_margin_{side}")(12)
        self.set_child(root)

        picture = Gtk.Picture(paintable=self.video_sink.props.paintable)
        picture.set_content_fit(Gtk.ContentFit.CONTAIN)
        picture.set_vexpand(True)
        frame = Gtk.Frame(child=picture)
        root.append(frame)

        # :: transport
        row = Gtk.Box(spacing=8)
        self.play_btn = Gtk.Button(icon_name="media-playback-start-symbolic", tooltip_text="Play / pause (Space)")
        self.play_btn.connect("clicked", lambda *_: self.toggle_play())
        row.append(self.play_btn)
        self.seek = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, max(self.duration, 0.01), 0.05)
        self.seek.set_draw_value(False)
        self.seek.set_hexpand(True)
        self.seek.connect("change-value", self.on_seek)
        row.append(self.seek)
        self.pos_label = Gtk.Label(label=f"00:00.0 / {fmt(self.duration)}")
        self.pos_label.add_css_class("monospace")
        row.append(self.pos_label)
        root.append(row)

        grid = Gtk.Grid(column_spacing=8, row_spacing=8)
        root.append(grid)

        # :: trim
        grid.attach(self._heading("Trim"), 0, 0, 1, 1)
        self.start_spin = self._spin(0)
        self.end_spin = self._spin(self.duration)
        self.start_spin.connect("value-changed", self.on_start_changed)
        self.end_spin.connect("value-changed", self.on_end_changed)
        trim = Gtk.Box(spacing=6)
        trim.append(Gtk.Label(label="Start"))
        trim.append(self.start_spin)
        trim.append(self._button("Set at playhead (i)", self.set_start_here))
        trim.append(Gtk.Label(label="   End"))
        trim.append(self.end_spin)
        trim.append(self._button("Set at playhead (o)", self.set_end_here))
        self.len_label = Gtk.Label()
        self.len_label.set_margin_start(12)
        self.len_label.add_css_class("dim-label")
        trim.append(self.len_label)
        grid.attach(trim, 1, 0, 1, 1)

        # :: sound
        grid.attach(self._heading("Sound"), 0, 1, 1, 1)
        snd = Gtk.Box(spacing=6)
        self.sound_btn = self._button("Add sound…", self.pick_sound)
        snd.append(self.sound_btn)
        self.clear_btn = Gtk.Button(icon_name="edit-clear-symbolic", tooltip_text="Remove sound", sensitive=False)
        self.clear_btn.connect("clicked", lambda *_: self.set_sound(None))
        snd.append(self.clear_btn)
        snd.append(Gtk.Label(label="   Starts"))
        self.offset_spin = self._spin(0)
        self.offset_spin.set_tooltip_text("Seconds into the trimmed clip before the sound begins")
        self.offset_spin.connect("value-changed", lambda *_: self.resync_sound())
        snd.append(self.offset_spin)
        snd.append(Gtk.Label(label="s in   Volume"))
        self.vol = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 2, 0.05)
        self.vol.set_value(1.0)
        self.vol.set_size_request(140, -1)
        self.vol.set_format_value_func(lambda _s, v: f"{round(v * 100)}%")
        self.vol.connect("value-changed", lambda s: self.sound_player.set_property("volume", s.get_value()))
        snd.append(self.vol)
        self.keep_audio = Gtk.CheckButton(label="Keep recording's audio", active=self.has_audio, sensitive=self.has_audio)
        if not self.has_audio:
            self.keep_audio.set_tooltip_text("This recording has no audio track")
        self.keep_audio.connect("toggled", lambda c: self.player.set_property("mute", not c.get_active()))
        self.keep_audio.set_margin_start(12)
        snd.append(self.keep_audio)
        grid.attach(snd, 1, 1, 1, 1)
        for w in (self.offset_spin, self.vol):
            w.set_sensitive(False)

        # :: actions
        bar = Gtk.Box(spacing=8)
        bar.set_margin_top(4)
        delete = self._button("Delete", self.confirm_delete)
        delete.add_css_class("destructive-action")
        bar.append(delete)
        self.status = Gtk.Label(hexpand=True, xalign=0)
        self.status.add_css_class("dim-label")
        bar.append(self.status)
        self.progress = Gtk.ProgressBar(visible=False, valign=Gtk.Align.CENTER)
        self.progress.set_size_request(180, -1)
        bar.append(self.progress)
        self.save_as_btn = self._button("Save As…", self.save_as)
        bar.append(self.save_as_btn)
        self.save_btn = self._button("Save", self.save)
        self.save_btn.add_css_class("suggested-action")
        self.save_btn.set_tooltip_text("Replace the original recording")
        bar.append(self.save_btn)
        root.append(bar)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", self.on_key)
        self.add_controller(keys)
        self.connect("close-request", self.on_close)

        self.update_len()
        GLib.timeout_add(50, self.tick)

    # :: --- small widget helpers ------------------------------------------
    def _heading(self, text):
        lbl = Gtk.Label(label=text, xalign=0)
        lbl.add_css_class("heading")
        return lbl

    def _spin(self, value):
        s = Gtk.SpinButton.new_with_range(0, max(self.duration, 0.01), 0.1)
        s.set_digits(1)
        s.set_value(value)
        return s

    def _button(self, label, cb):
        b = Gtk.Button(label=label)
        b.connect("clicked", lambda *_: cb())
        return b

    # :: --- playback ------------------------------------------------------
    def position(self):
        ok, pos = self.player.query_position(Gst.Format.TIME)
        return pos / Gst.SECOND if ok else 0.0

    def seek_to(self, t):
        self.player.seek_simple(
            Gst.Format.TIME, Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE, int(max(t, 0) * Gst.SECOND)
        )
        self.resync_sound()

    def toggle_play(self):
        if self.playing:
            self.pause()
            return
        start, end = self.start_spin.get_value(), self.end_spin.get_value()
        pos = self.position()
        if pos < start - 0.05 or pos >= end - 0.05:
            self.seek_to(start)
        self.player.set_state(Gst.State.PLAYING)
        self.playing = True
        self.play_btn.set_icon_name("media-playback-pause-symbolic")

    def pause(self):
        self.player.set_state(Gst.State.PAUSED)
        self.playing = False
        self.play_btn.set_icon_name("media-playback-start-symbolic")
        self.resync_sound()

    def resync_sound(self):
        # :: Drop the overlay; tick() restarts it at the right spot. Cheaper and
        # :: less fiddly than keeping two pipelines on one clock.
        if self.sound_playing:
            self.sound_player.set_state(Gst.State.PAUSED)
            self.sound_playing = False

    def tick(self):
        pos = self.position()
        start, end = self.start_spin.get_value(), self.end_spin.get_value()
        if self.playing and pos >= end:
            self.pause()
            self.seek_to(start)
            pos = start
        self.seek.set_value(pos)
        self.pos_label.set_label(f"{fmt(pos)} / {fmt(self.duration)}")

        if self.playing and self.sound:
            into_sound = pos - start - self.offset_spin.get_value()
            if into_sound >= 0 and not self.sound_playing:
                self.sound_player.seek_simple(
                    Gst.Format.TIME, Gst.SeekFlags.FLUSH | Gst.SeekFlags.ACCURATE, int(into_sound * Gst.SECOND)
                )
                self.sound_player.set_state(Gst.State.PLAYING)
                self.sound_playing = True
            elif into_sound < 0 and self.sound_playing:
                self.resync_sound()
        return True

    def on_seek(self, _scale, _scroll, value):
        self.seek_to(min(max(value, 0), self.duration))
        return False

    # :: --- trim ----------------------------------------------------------
    def on_start_changed(self, spin):
        if spin.get_value() > self.end_spin.get_value() - MIN_LEN:
            spin.set_value(max(self.end_spin.get_value() - MIN_LEN, 0))
        self.update_len()
        if not self.playing:
            self.seek_to(spin.get_value())

    def on_end_changed(self, spin):
        if spin.get_value() < self.start_spin.get_value() + MIN_LEN:
            spin.set_value(min(self.start_spin.get_value() + MIN_LEN, self.duration))
        self.update_len()
        if not self.playing:
            self.seek_to(spin.get_value())

    def set_start_here(self):
        self.start_spin.set_value(self.position())

    def set_end_here(self):
        self.end_spin.set_value(self.position())

    def update_len(self):
        self.len_label.set_label(f"Length {self.end_spin.get_value() - self.start_spin.get_value():.1f}s")

    # :: --- sound ---------------------------------------------------------
    def pick_sound(self):
        filt = Gtk.FileFilter(name="Audio")
        filt.add_mime_type("audio/*")
        filters = Gio.ListStore.new(Gtk.FileFilter)
        filters.append(filt)
        dlg = Gtk.FileDialog(title="Choose a sound", filters=filters, default_filter=filt)
        music = Path.home() / "Music"
        if music.is_dir():
            dlg.set_initial_folder(Gio.File.new_for_path(str(music)))

        def done(d, res):
            try:
                f = d.open_finish(res)
            except GLib.Error:
                return
            self.set_sound(Path(f.get_path()))

        dlg.open(self, None, done)

    def set_sound(self, path):
        self.resync_sound()
        self.sound_player.set_state(Gst.State.NULL)
        self.sound = path
        if path:
            self.sound_player.set_property("uri", path.resolve().as_uri())
            self.sound_player.set_property("volume", self.vol.get_value())
            self.sound_player.set_state(Gst.State.PAUSED)
            self.sound_btn.set_label(f"♪ {path.name}")
        else:
            self.sound_btn.set_label("Add sound…")
        for w in (self.clear_btn, self.offset_spin, self.vol):
            w.set_sensitive(path is not None)

    # :: --- export --------------------------------------------------------
    def ffmpeg_args(self, out, encoder):
        start, end = self.start_spin.get_value(), self.end_spin.get_value()
        keep = self.has_audio and self.keep_audio.get_active()
        args = ["ffmpeg", "-hide_banner", "-y", "-nostats", "-progress", "pipe:1",
                "-ss", f"{start:.3f}", "-to", f"{end:.3f}", "-i", str(self.path)]
        audio_map = "0:a:0" if keep else None
        if self.sound:
            args += ["-i", str(self.sound)]
            delay = int(self.offset_spin.get_value() * 1000)
            graph = f"[1:a:0]volume={self.vol.get_value():.2f},adelay={delay}:all=1[snd]"
            if keep:
                # :: normalize=0: amix otherwise halves both inputs.
                graph += ";[0:a:0][snd]amix=inputs=2:duration=longest:normalize=0[aout]"
                audio_map = "[aout]"
            else:
                audio_map = "[snd]"
            args += ["-filter_complex", graph]
        args += ["-map", "0:v:0", *encoder, "-pix_fmt", "yuv420p"]
        args += ["-map", audio_map, "-c:a", "aac", "-b:a", "192k"] if audio_map else ["-an"]
        # :: -t caps an overlay sound longer than the clip.
        args += ["-t", f"{end - start:.3f}", "-movflags", "+faststart", str(out)]
        return args

    def export(self, out, on_done):
        if self.busy:
            return
        self.busy = True
        self.pause()
        for w in (self.save_btn, self.save_as_btn):
            w.set_sensitive(False)
        self.progress.set_visible(True)
        self.progress.set_fraction(0)
        self.status.set_label("Encoding…")
        length = self.end_spin.get_value() - self.start_spin.get_value()

        def run():
            err = ""
            for enc in ENCODERS:
                proc = subprocess.Popen(self.ffmpeg_args(out, enc), stdout=subprocess.PIPE,
                                        stderr=subprocess.PIPE, text=True)
                stderr = []
                t = threading.Thread(target=lambda: stderr.extend(proc.stderr), daemon=True)
                t.start()
                for line in proc.stdout:
                    if line.startswith("out_time_us="):
                        try:
                            frac = int(line.split("=", 1)[1]) / 1e6 / max(length, 0.01)
                        except ValueError:
                            continue
                        GLib.idle_add(self.progress.set_fraction, min(max(frac, 0), 1))
                proc.wait()
                t.join()
                if proc.returncode == 0:
                    GLib.idle_add(self.finish, True, "", on_done)
                    return
                err = "".join(stderr[-8:])
            GLib.idle_add(self.finish, False, err, on_done)

        threading.Thread(target=run, daemon=True).start()

    def finish(self, ok, err, on_done):
        self.busy = False
        self.progress.set_visible(False)
        for w in (self.save_btn, self.save_as_btn):
            w.set_sensitive(True)
        if ok:
            on_done()
        else:
            self.status.set_label("Export failed — see terminal / notification")
            print(err, file=sys.stderr)
            notify("Recording", f"Export failed:\n{err.strip().splitlines()[-1] if err.strip() else 'unknown error'}")
        return False

    def save(self):
        tmp = self.path.with_name(f".{self.path.stem}.rec-edit.mp4")

        def done():
            os.replace(tmp, self.path)
            copy_path(self.path)
            notify("Recording", f"Saved {self.path.name} — path copied")
            self.quit()

        self.export(tmp, done)

    def save_as(self):
        dlg = Gtk.FileDialog(title="Save recording as", initial_name=self.path.name)
        dlg.set_initial_folder(Gio.File.new_for_path(str(last_dir())))

        def picked(d, res):
            try:
                f = d.save_finish(res)
            except GLib.Error:
                return
            out = Path(f.get_path())
            if out.suffix.lower() != ".mp4":
                out = out.with_suffix(out.suffix + ".mp4") if out.suffix else out.with_suffix(".mp4")
            if out.resolve() == self.path.resolve():
                self.save()
                return

            def done():
                remember_dir(out.parent)
                copy_path(out)
                notify("Recording", f"Saved {out.name} to {out.parent} — path copied")
                self.quit()

            self.export(out, done)

        dlg.save(self, None, picked)

    def confirm_delete(self):
        dlg = Gtk.AlertDialog(message=f"Delete {self.path.name}?", detail="The recording will be removed from disk.",
                              buttons=["Cancel", "Delete"], cancel_button=0, default_button=0)

        def answered(d, res):
            try:
                if d.choose_finish(res) != 1:
                    return
            except GLib.Error:
                return
            self.path.unlink(missing_ok=True)
            notify("Recording", f"Deleted {self.path.name}")
            self.quit()

        dlg.choose(self, None, answered)

    # :: --- misc ----------------------------------------------------------
    def on_key(self, _ctl, keyval, _code, state):
        if state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK):
            return False
        typing = isinstance(self.get_focus(), Gtk.Text)  # focus is in a spin button
        if keyval == Gdk.KEY_Escape:
            self.close()
        elif typing:
            return False
        elif keyval == Gdk.KEY_space:
            self.toggle_play()
        elif keyval == Gdk.KEY_i:
            self.set_start_here()
        elif keyval == Gdk.KEY_o:
            self.set_end_here()
        else:
            return False
        return True

    def on_close(self, *_):
        if self.busy:
            return True  # don't orphan a half-written file
        self.player.set_state(Gst.State.NULL)
        self.sound_player.set_state(Gst.State.NULL)
        return False

    def quit(self):
        self.on_close()
        self.destroy()


def main():
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_file():
        print("usage: rec-edit.py RECORDING.mp4", file=sys.stderr)
        return 1
    path = Path(sys.argv[1])
    Gst.init(None)
    app = Gtk.Application(application_id=APP_ID, flags=Gio.ApplicationFlags.NON_UNIQUE)

    def activate(a):
        Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", True)
        Editor(a, path).present()

    app.connect("activate", activate)
    return app.run([sys.argv[0]])


if __name__ == "__main__":
    sys.exit(main())
