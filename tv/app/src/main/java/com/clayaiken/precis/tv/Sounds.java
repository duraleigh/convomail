package com.clayaiken.precis.tv;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.Looper;

/**
 * The sounds for a new email. Each is made here from plain tones when it
 * plays, so the app carries no sound files and nothing is downloaded.
 * They play at the TV's own volume.
 */
final class Sounds {
    static final String[] NAMES = {"Off", "Chime", "Bell", "Ping", "Marimba", "Rise", "Glass"};

    private static final int RATE = 44100;
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    private Sounds() {
    }

    /** Plays sound [which] (0 is Off, and plays nothing). */
    static void play(int which) {
        if (which <= 0 || which >= NAMES.length) {
            return;
        }
        new Thread(() -> {
            short[] pcm = make(which);
            try {
                AudioTrack track = new AudioTrack.Builder()
                        .setAudioAttributes(new AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_MEDIA)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build())
                        .setAudioFormat(new AudioFormat.Builder()
                                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                                .setSampleRate(RATE)
                                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                                .build())
                        .setTransferMode(AudioTrack.MODE_STATIC)
                        .setBufferSizeInBytes(pcm.length * 2)
                        .build();
                track.write(pcm, 0, pcm.length);
                track.play();
                long ms = pcm.length * 1000L / RATE + 300;
                MAIN.postDelayed(track::release, ms);
            } catch (RuntimeException e) {
                // No sound this time; the page goes on as it was.
            }
        }).start();
    }

    /** The sound as 16-bit samples. */
    static short[] make(int which) {
        float[] out;
        switch (which) {
            case 1: // Chime: two soft notes, high then higher.
                out = new float[samples(1.4)];
                tone(out, 0.00, 880.00, 1.2, 0.8, 4.0, new double[][] {{1, 1}, {2, 0.18}});
                tone(out, 0.16, 1318.51, 1.2, 0.7, 4.0, new double[][] {{1, 1}, {2, 0.15}});
                break;
            case 2: // Bell: one struck bell with its uneven overtones.
                out = new float[samples(2.0)];
                tone(out, 0.00, 784.00, 2.0, 0.9, 2.2, new double[][] {{1, 1}, {2.76, 0.45}, {5.40, 0.22}, {8.93, 0.10}});
                break;
            case 3: // Ping: one short high note.
                out = new float[samples(0.5)];
                tone(out, 0.00, 1760.00, 0.5, 0.8, 11.0, new double[][] {{1, 1}, {3, 0.08}});
                break;
            case 4: // Marimba: two wooden notes.
                out = new float[samples(0.9)];
                tone(out, 0.00, 783.99, 0.8, 0.9, 9.0, new double[][] {{1, 1}, {4, 0.30}, {10, 0.05}});
                tone(out, 0.13, 1046.50, 0.8, 0.9, 9.0, new double[][] {{1, 1}, {4, 0.30}, {10, 0.05}});
                break;
            case 5: // Rise: three notes going up.
                out = new float[samples(1.2)];
                tone(out, 0.00, 1046.50, 0.9, 0.7, 6.0, new double[][] {{1, 1}, {2, 0.12}});
                tone(out, 0.11, 1318.51, 0.9, 0.7, 6.0, new double[][] {{1, 1}, {2, 0.12}});
                tone(out, 0.22, 1567.98, 0.9, 0.7, 6.0, new double[][] {{1, 1}, {2, 0.12}});
                break;
            default: // Glass: a light, ringing tap.
                out = new float[samples(1.8)];
                tone(out, 0.00, 2093.00, 1.8, 0.6, 3.0, new double[][] {{1, 1}, {2.0, 0.10}, {3.01, 0.05}});
                tone(out, 0.08, 1567.98, 1.6, 0.4, 3.5, new double[][] {{1, 1}, {2.0, 0.10}});
                break;
        }
        float peak = 0.0001f;
        for (float v : out) {
            peak = Math.max(peak, Math.abs(v));
        }
        short[] pcm = new short[out.length];
        float scale = 0.6f * 32767 / peak;
        for (int i = 0; i < out.length; i++) {
            pcm[i] = (short) Math.round(out[i] * scale);
        }
        return pcm;
    }

    private static int samples(double seconds) {
        return (int) (seconds * RATE);
    }

    /**
     * Adds one note at [start] seconds: [partials] are {times the note, how
     * loud}; it fades by [decay] each second and starts with no click.
     */
    private static void tone(float[] out, double start, double freq, double length, double loud, double decay, double[][] partials) {
        int from = (int) (start * RATE);
        int n = Math.min(out.length - from, (int) (length * RATE));
        int attack = (int) (0.005 * RATE);
        for (int i = 0; i < n; i++) {
            double t = (double) i / RATE;
            double v = 0;
            for (double[] p : partials) {
                // Higher overtones fade sooner, as they do on a real bell or bar.
                v += p[1] * Math.sin(2 * Math.PI * freq * p[0] * t) * Math.exp(-decay * t * (1 + 0.3 * (p[0] - 1)));
            }
            double env = loud * Math.exp(-decay * t * 0.2) * (i < attack ? (double) i / attack : 1.0);
            // The last 20 ms go to silence, so a cut-off never clicks.
            int left = n - i;
            if (left < 0.02 * RATE) {
                env *= left / (0.02 * RATE);
            }
            out[from + i] += (float) (v * env);
        }
    }
}
