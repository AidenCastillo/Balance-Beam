import serial
import struct
import threading
import time
import matplotlib.pyplot as plt
import matplotlib.animation as animation
from matplotlib.widgets import Button, TextBox

UART_PORT = 'COM3'
UART_BAUD = 9600
TICKS_PER_CM = 725.0
SENSOR_OFFSET_CM = 0.0

try:
    ser = serial.Serial(UART_PORT, UART_BAUD, timeout=0.05)
    print(f"Connected to {UART_PORT} at {UART_BAUD} baud.")
except Exception as e:
    print(f"Error opening serial port: {e}")
    ser = None

BOOT_STAGE_MAP = {
    0: "CALIB: TILT DOWN (MIN)",
    1: "CALIB: CAPTURE MIN",
    2: "CALIB: TILT UP (MAX)",
    3: "CALIB: CAPTURE MAX",
    4: "CALIB: CALC MIDPOINT",
    5: "CALIB: STABILIZING"
}

data_lock = threading.Lock()
latest_pos_ticks = 17110
latest_target_ticks = 17110
latest_pwm_ticks = 150000
latest_stage = "WAITING FOR FPGA..."
is_paused = False
global_time_step = 0

time_data = []
pos_cm_data = []
target_cm_data = []
pwm_ms_data = []

def uart_polling_thread():
    global latest_pos_ticks, latest_target_ticks, latest_pwm_ticks, latest_stage
    rx_buffer = bytearray()

    while True:
        if ser and ser.is_open:
            try:
                if ser.in_waiting > 0:
                    rx_buffer.extend(ser.read(ser.in_waiting))

                    # Look for 8-byte aligned frames starting with 0xAA
                    while len(rx_buffer) >= 8:
                        if rx_buffer[0] != 0xAA:
                            rx_buffer.pop(0)
                            continue

                        packet = rx_buffer[:8]
                        del rx_buffer[:8]

                        # Unpack Big-Endian: Header(B), Flags(B), Pos(H), Target(H), PWM_Div4(H)
                        _, flags, pos_ticks, target_ticks, pwm_scaled = struct.unpack('>BBHHH', packet)

                        boot_state = (flags >> 4) & 0x0F
                        calib_done = (flags >> 3) & 0x01
                        pwm_full_ticks = pwm_scaled * 4

                        with data_lock:
                            latest_pos_ticks = pos_ticks
                            latest_target_ticks = target_ticks
                            latest_pwm_ticks = pwm_full_ticks
                            if calib_done:
                                latest_stage = "ACTIVE PID BALANCING"
                            else:
                                latest_stage = BOOT_STAGE_MAP.get(boot_state, f"CALIB STATE {boot_state}")

            except Exception as e:
                print(f"UART read error: {e}")
        time.sleep(0.005)

thread = threading.Thread(target=uart_polling_thread, daemon=True)
thread.start()

fig = plt.figure(figsize=(14, 8.5))
gs = fig.add_gridspec(2, 2, width_ratios=[2.8, 1.2], height_ratios=[1, 1])
plt.subplots_adjust(bottom=0.20, right=0.95, wspace=0.25, hspace=0.28)
fig.suptitle('FPGA Ball & Beam PID Telemetry Dashboard', fontsize=14, fontweight='bold')

ax1 = fig.add_subplot(gs[0, 0])
ax2 = fig.add_subplot(gs[1, 0], sharex=ax1)

# Right-hand System Monitor Panel
ax3 = fig.add_subplot(gs[:, 1])
ax3.axis('off')
ax3.patch.set_facecolor('#f7f9fa')

text_title   = ax3.text(0.05, 0.94, "BEAM TELEMETRY", fontsize=12, fontweight='bold', color='#2c3e50')
text_target  = ax3.text(0.05, 0.84, "", fontsize=11, color='firebrick', fontweight='semibold')
text_actual  = ax3.text(0.05, 0.72, "", fontsize=11, color='royalblue', fontweight='semibold')
text_error   = ax3.text(0.05, 0.60, "", fontsize=11, color='darkviolet', fontweight='semibold')
text_pwm     = ax3.text(0.05, 0.46, "", fontsize=11, color='forestgreen', fontweight='semibold')
text_stage   = ax3.text(0.05, 0.30, "", fontsize=11, color='#d35400', fontweight='bold')
text_note    = ax3.text(0.05, 0.14, "Hardware Override:\nSW[15] = Force Tilt Down\nCPU_RESETN = Re-Calibrate", fontsize=9.5, color='#7f8c8d')

# Top Plot: Ball Position vs Target Setpoint (cm)
line_pos, = ax1.plot([], [], label='Ball Position (cm)', color='royalblue', lw=2)
line_target, = ax1.plot([], [], label='Target Setpoint (cm)', color='firebrick', linestyle='--', lw=1.8)
ax1.set_ylabel('Distance from Sensor (cm)')
ax1.set_ylim(0, 62)
ax1.grid(True, alpha=0.3)
ax1.legend(loc='upper right')

# Bottom Plot: Servo PWM Output (ms)
line_pwm, = ax2.plot([], [], label='Servo PWM Pulse (ms)', color='forestgreen', lw=2)
ax2.axhline(1.50, color='gray', linestyle=':', lw=1, label='Level Center (1.50 ms)')
ax2.set_ylabel('Servo Pulse Width (ms)')
ax2.set_xlabel('Telemetry Frames (~60 ms / tick)')
ax2.set_ylim(0.95, 2.05)
ax2.grid(True, alpha=0.3)
ax2.legend(loc='upper right')

# Control Buttons
ax_pause = plt.axes([0.12, 0.06, 0.14, 0.045])
btn_pause = Button(ax_pause, 'PAUSE / RESUME', color='#34495e', hovercolor='#2c3e50')
btn_pause.label.set_color('white')
btn_pause.label.set_weight('bold')

ax_clear = plt.axes([0.28, 0.06, 0.14, 0.045])
btn_clear = Button(ax_clear, 'CLEAR GRAPH', color='#e67e22', hovercolor='#d35400')
btn_clear.label.set_color('white')
btn_clear.label.set_weight('bold')

def send_target_cm(text):
    if not (ser and ser.is_open):
        print("Serial port not connected.")
        return
    try:
        cm_val = float(text)
        # Convert cm to scaled ticks (ticks / 8)
        scaled_ticks = int(round((cm_val + SENSOR_OFFSET_CM) * TICKS_PER_CM))
        scaled_ticks = max(0, min(65535, scaled_ticks))

        # Pack Big-Endian: 0x55 Header + 16-bit unsigned integer
        cmd_packet = struct.pack('>BH', 0x55, scaled_ticks)
        ser.write(cmd_packet)
        print(f"Sent new target: {cm_val:.1f} cm ({scaled_ticks} scaled ticks)")
    except ValueError:
        print(f"Invalid number entered: '{text}'")

ax_textbox = plt.axes([0.55, 0.06, 0.12, 0.045])
txt_target = TextBox(ax_textbox, 'Set Target (cm): ', initial='29.5')
txt_target.on_submit(send_target_cm)


def toggle_pause(event):
    global is_paused
    is_paused = not is_paused

def clear_graph(event):
    global global_time_step
    time_data.clear()
    pos_cm_data.clear()
    target_cm_data.clear()
    pwm_ms_data.clear()
    global_time_step = 0

btn_pause.on_clicked(toggle_pause)
btn_clear.on_clicked(clear_graph)

def init():
    line_pos.set_data([], [])
    line_target.set_data([], [])
    line_pwm.set_data([], [])
    return line_pos, line_target, line_pwm

def update(frame):
    global global_time_step
    if is_paused:
        return (line_pos, line_target, line_pwm, text_target,
                text_actual, text_error, text_pwm, text_stage)

    with data_lock:
        curr_pos_ticks = latest_pos_ticks
        curr_target_ticks = latest_target_ticks
        curr_pwm_ticks = latest_pwm_ticks
        curr_stage = latest_stage

    # Convert 100MHz FPGA ticks to physical units
    pos_cm = (curr_pos_ticks / TICKS_PER_CM) - SENSOR_OFFSET_CM
    target_cm = (curr_target_ticks / TICKS_PER_CM) - SENSOR_OFFSET_CM
    error_cm = target_cm - pos_cm
    pwm_ms = curr_pwm_ticks / 100000.0  # 100,000 ticks = 1.0 ms; 200,000 ticks = 2.0 ms

    global_time_step += 1
    time_data.append(global_time_step)
    pos_cm_data.append(pos_cm)
    target_cm_data.append(target_cm)
    pwm_ms_data.append(pwm_ms)

    if len(time_data) > 300:
        time_data.pop(0)
        pos_cm_data.pop(0)
        target_cm_data.pop(0)
        pwm_ms_data.pop(0)

    if len(time_data) > 0:
        line_pos.set_data(time_data, pos_cm_data)
        line_target.set_data(time_data, target_cm_data)
        line_pwm.set_data(time_data, pwm_ms_data)
        ax1.set_xlim(min(time_data), max(100, max(time_data)))

        text_target.set_text(f"Target Setpoint:\n {target_cm:.1f} cm ({curr_target_ticks} ticks)")
        text_actual.set_text(f"Ball Position:\n {pos_cm:.1f} cm ({curr_pos_ticks} ticks)")
        text_error.set_text(f"Position Error:\n {error_cm:+.1f} cm")
        text_pwm.set_text(f"Servo PWM Output:\n {pwm_ms:.3f} ms ({curr_pwm_ticks})")
        text_stage.set_text(f"SYSTEM STATE:\n {curr_stage}")

    return (line_pos, line_target, line_pwm, text_target,
            text_actual, text_error, text_pwm, text_stage)

ani = animation.FuncAnimation(
    fig, update, init_func=init, blit=False, interval=50, cache_frame_data=False
)
plt.show()

if ser and ser.is_open:
    ser.close()
