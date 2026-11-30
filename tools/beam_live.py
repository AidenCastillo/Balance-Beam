# Live view of the balance beam over USB (COM3, 9600 baud).
# Shows raw and filtered ball distance, the target, beam angle and servo pulse.
# The filtered line copies what bba.v does: median of the last 3 pings, then a
# smoothed value that moves 1/4 of the way each sample unless the jump is > 1.5 cm.
# Needs:  pip install pyserial matplotlib
# Run:  python beam_live.py [COMx]   (default COM3; close the UART Graph app first, only one program can use COM3)
import struct, sys, threading, time, collections
import serial
import matplotlib.pyplot as plt
import matplotlib.animation as animation

PORT = sys.argv[1] if len(sys.argv) > 1 else 'COM3'
BAUD = 9600
TICKS_PER_CM = 5800.0
WINDOW_S = 20

ser = serial.Serial(PORT, BAUD, timeout=0.05)
lock = threading.Lock()
N = int(WINDOW_S * 17)
t_d, raw_d, filt_d, tgt_d, ang_d, ms_d = (collections.deque(maxlen=N) for _ in range(6))
status = {'text': 'waiting for data...'}

def reader():
    buf = bytearray(); hist = []; filt = None; t0 = time.time()
    while True:
        buf.extend(ser.read(256))
        while len(buf) >= 8:
            if buf[0] != 0xAA:
                buf.pop(0); continue
            _, f, pos, tgt, pwm = struct.unpack('>BBHHH', bytes(buf[:8])); del buf[:8]
            pos_t, tgt_t, pwm_t = pos * 8, tgt * 8, pwm * 4
            hist = (hist + [pos_t])[-3:]
            med = sorted(hist)[len(hist) // 2]
            if filt is None or abs(med - filt) > 8700: filt = med
            else: filt += (med - filt) / 4
            angle = (pwm_t - 150000) * 982 / 65536 / 10.0
            with lock:
                t_d.append(time.time() - t0)
                raw_d.append(pos_t / TICKS_PER_CM); filt_d.append(filt / TICKS_PER_CM)
                tgt_d.append(tgt_t / TICKS_PER_CM); ang_d.append(angle); ms_d.append(pwm_t / 100000.0)
                cal = (f >> 3) & 1
                status['text'] = ("%s   ball %.1f cm   target %.1f cm   error %+.1f cm   angle %+.1f deg   servo %.3f ms   %s%s%s" % (
                    'BALANCING' if cal else 'CALIBRATING', filt / TICKS_PER_CM, tgt_t / TICKS_PER_CM,
                    (tgt_t - filt) / TICKS_PER_CM, angle, pwm_t / 100000.0,
                    '[I on] ' if (f >> 1) & 1 else '', '[I adding] ' if f & 1 else '', '[BUMP]' if (f >> 2) & 1 else ''))

threading.Thread(target=reader, daemon=True).start()

fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(12, 7), sharex=True)
fig.suptitle('Balance beam live view')
l_raw, = ax1.plot([], [], color='0.7', lw=1, label='raw ping')
l_filt, = ax1.plot([], [], lw=2, label='filtered (what the controller uses)')
l_tgt, = ax1.plot([], [], 'r--', lw=1.5, label='target')
ax1.set_ylabel('distance from sensor (cm)'); ax1.legend(loc='upper left'); ax1.grid(alpha=0.3)
l_ang, = ax2.plot([], [], lw=2, label='beam angle (deg)')
ax2.set_ylabel('angle (deg)'); ax2.set_xlabel('time (s)'); ax2.grid(alpha=0.3)
ax2b = ax2.twinx(); l_ms, = ax2b.plot([], [], color='tab:green', lw=1, label='servo pulse (ms)')
ax2b.set_ylabel('servo pulse (ms)')
txt = fig.text(0.01, 0.01, '', family='monospace')

def update(_):
    with lock:
        t = list(t_d)
        if not t: return
        l_raw.set_data(t, list(raw_d)); l_filt.set_data(t, list(filt_d)); l_tgt.set_data(t, list(tgt_d))
        l_ang.set_data(t, list(ang_d)); l_ms.set_data(t, list(ms_d)); txt.set_text(status['text'])
    ax1.set_xlim(max(0, t[-1] - WINDOW_S), max(WINDOW_S, t[-1]))
    ax1.set_ylim(0, 62)
    ax2.set_ylim(-20, 20); ax2b.set_ylim(1.0, 2.0)

ani = animation.FuncAnimation(fig, update, interval=100, cache_frame_data=False)
plt.show()
