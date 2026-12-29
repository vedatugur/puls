# device: SMC-PAD
# Puls lights for the M-VAVE SMC-PAD. The pads, knobs and keys send what the
# factory program sends; the lights show what Puls plays. Shift + Record goes
# back to the factory program.
#
# From Puls, on MIDI channel 16:
#   CC 0-15   a pad's light: 64 = bright, then two bits each of red, green, blue
#   CC 24-29  a key's light, by the number the key sends (24 = NOTE REPEAT)
#   CC 126    Puls is there
# To Puls, on MIDI channel 16:
#   CC 127    this script is there (1 = just started, send every light)

pad_bank = 0
knob_bank = 0
held_0 = 0
held_1 = 0
keys = 0
down = 0
linked = 0
light_0 = 0
light_1 = 0
light_2 = 0
light_3 = 0
MIDDLE = 64 | (64 << 7) | (64 << 14) | (64 << 21)
knob_0 = MIDDLE
knob_1 = MIDDLE
knob_2 = MIDDLE
knob_3 = MIDDLE

def get7(a, b, c, d, i):
    shift = (i & 3) * 7
    if i < 4:
        return (a >> shift) & 127
    if i < 8:
        return (b >> shift) & 127
    if i < 12:
        return (c >> shift) & 127
    return (d >> shift) & 127

def put7(packed, i, value):
    shift = (i & 3) * 7
    return (packed & ~(127 << shift)) | (value << shift)

def set_light(i, value):
    global light_0, light_1, light_2, light_3
    if i < 4:
        light_0 = put7(light_0, i, value)
    elif i < 8:
        light_1 = put7(light_1, i, value)
    elif i < 12:
        light_2 = put7(light_2, i, value)
    else:
        light_3 = put7(light_3, i, value)

def set_knob(i, value):
    global knob_0, knob_1, knob_2, knob_3
    if i < 4:
        knob_0 = put7(knob_0, i, value)
    elif i < 8:
        knob_1 = put7(knob_1, i, value)
    elif i < 12:
        knob_2 = put7(knob_2, i, value)
    else:
        knob_3 = put7(knob_3, i, value)

def paint(i):
    if (held_0 | held_1) & (1 << i):
        led.set(i, 0xFFFFFF)
        return
    if pad_bank:
        led.set(i, 0x141428)
        return
    if not linked:
        led.set(i, 0x280028)
        return
    v = get7(light_0, light_1, light_2, light_3, i)
    k = 85 if v & 64 else 14
    led.set(i, (((v >> 4) & 3) * k << 16) | (((v >> 2) & 3) * k << 8) | ((v & 3) * k))

def paint_all():
    for i in range(16):
        paint(i)

def key_led(cc):
    return 25 if cc == 24 else cc - 9

def paint_key(cc):
    bit = 1 << (cc - 24)
    led.set(key_led(cc), 1 if (keys | down) & bit else 0)

def on_start():
    paint_all()
    led.set(22, 0)
    led.set(23, 0)
    for cc in range(24, 30):
        paint_key(cc)
    midi.cc(midi.DEFAULT, 15, 127, 1)
    timer.every(1500, 0)

def on_timer(token):
    global linked, keys
    if linked:
        linked = linked - 1
        if linked == 0:
            keys = 0
            for cc in range(24, 30):
                paint_key(cc)
            paint_all()
    midi.cc(midi.DEFAULT, 15, 127, 0 if linked else 1)

def on_midi(message):
    global linked, keys
    if message.length != 3:
        return
    if message.data[0] != 0xBF:
        return
    n = message.data[1]
    v = message.data[2]
    first = linked == 0
    linked = 3
    if n < 16:
        set_light(n, v)
        paint(n)
    elif 24 <= n and n < 30:
        bit = 1 << (n - 24)
        keys = (keys | bit) if v else (keys & ~bit)
        paint_key(n)
    if first:
        paint_all()

def key(cc, value):
    global down
    bit = 1 << (cc - 24)
    if value == 1:
        down = down | bit
        midi.cc(midi.DEFAULT, 0, cc, 127)
        paint_key(cc)
    elif value != 2:
        down = down & ~bit
        midi.cc(midi.DEFAULT, 0, cc, 0)
        paint_key(cc)

def pad(i, raw):
    global held_0, held_1
    bit = 1 << i
    if (held_0 | held_1) & bit:
        midi.note_off(midi.DEFAULT, 9, 36 + i + (16 if held_1 & bit else 0), 64)
        held_0 = held_0 & ~bit
        held_1 = held_1 & ~bit
    if raw > 0:
        if pad_bank:
            held_1 = held_1 | bit
        else:
            held_0 = held_0 | bit
        midi.note_on(midi.DEFAULT, 9, 36 + i + pad_bank * 16, 30 + min(raw, 1023) * 97 // 1023)
    paint(i)

def on_event(event):
    global pad_bank, knob_bank
    i = event.id
    value = event.value
    if event.type == input.PAD:
        pad(i, value)
    elif event.type == input.BUTTON:
        if i == 1 and value == 1:
            pad_bank = 1 - pad_bank
            led.set(22, pad_bank)
            paint_all()
        elif i == 2 and value == 1:
            knob_bank = 1 - knob_bank
            led.set(23, knob_bank)
        elif 3 <= i and i <= 7:
            key(22 + i, value)
        elif i == 9:
            key(24, value)
    elif event.type == input.ENCODER and value != 0:
        n = i + knob_bank * 8
        speed = min(4, (abs(value) + 2) // 2)
        now = max(0, min(127, get7(knob_0, knob_1, knob_2, knob_3, n) + value * speed))
        set_knob(n, now)
        midi.cc(midi.DEFAULT, 0, 30 + n, now)
