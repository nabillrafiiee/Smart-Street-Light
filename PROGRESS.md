# Progress notes

## 2026-12-19

### Done today
- **ESP32 WiFi reset problem: the board is faulty.** It resets ("Brownout
  detector was triggered") the moment WiFi turns on, even with tiny WiFi-only
  test sketches and even after taking it off the expansion board. The code is
  not the cause. Decision: buy a new ESP32.
- **Firmware runs without WiFi for now.** `smart_street_light.ino` has
  `ENABLE_WIFI = false` (sensors and lamps only, no Supabase upload) and
  `DISABLE_BROWNOUT = false` (brownout protection back on).
- **Ultrasonic 3 moved** to TRIG **D22** / ECHO **D21**, so all three
  ultrasonic sensors sit on the same side of the board.
- **Lamps now turn fully off at 0%.** The PWM is switched off and the pin is
  held LOW.
- **Serial commands in the main firmware:** `off`, `on`, `0`-`100`, `auto`,
  `help` (Serial Monitor at 115200, line ending "Newline").
- **New lamp test sketch** `tools/lamp_test/lamp_test.ino`: patterns (chase,
  blink, knight, fade, steps) plus commands (`off`, `on`, `0`-`100`,
  `l1 50`, `speed 500`, `status`, `help`). All 3 lamps light one by one.
- **New WiFi connect test** `tools/wifi_connect_test/wifi_connect_test.ino`
  for checking the new board.
- **Fixed the dim glow at 0%.** Cause: each INA219 sat *after* the LED, so a
  tiny current flowed LED -> VIN- -> inside the INA219 -> GND, skipping the
  transistor. Rewired every lamp so the INA219 comes first:
  `+ rail -> VIN+ -> VIN- -> LED -> resistor -> transistor collector`,
  emitter -> GND. Lamps are now fully dark at 0%.
- **Upload tip:** an upload failed at about 10% at 921600 baud. Use
  Tools -> Upload Speed -> **115200**.

### Pin map (current)
| Sensor / part | Pins |
|---|---|
| Light sensor | VCC 3V3, GND, DO -> D34 |
| Rain sensor | VCC 3V3, GND, DO -> D13, AO -> D35 |
| Ultrasonic 1 | VCC 3V3, GND, TRIG -> D5, ECHO -> D18 |
| Ultrasonic 2 | VCC 3V3, GND, TRIG -> D16 (RX2), ECHO -> D17 (TX2) |
| Ultrasonic 3 | VCC 3V3, GND, TRIG -> **D22**, ECHO -> **D21** |
| INA219 x4 | VCC 3V3, GND, SDA -> D19, SCL -> D23 (0x40, 0x41, 0x44, 0x45) |
| Lamps 1 / 2 / 3 / B | D25 / D26 / D27 / D4 (transistor base, through a resistor) |

### Next
1. **Buy a new ESP32 DevKit V1 (30-pin)**, ideally with female pin headers so
   it plugs in instead of being soldered.
2. On the new board, run `tools/wifi_connect_test` (put the WiFi name and
   password in, 2.4 GHz). It should say `CONNECTED` and boot count should stay at 1.
3. Upload `smart_street_light.ino` (still `ENABLE_WIFI = false`) and check
   the lamps follow the rules: day = off, night = 30/60/80/100 % by traffic,
   rain = 100 %.
4. Set `ENABLE_WIFI = true`, upload, and check that `Upload: OK` appears and
   readings reach Supabase.
5. Then launch the Flutter app.
6. Later, when moving to the 12 V supply: connect the 12 V GND to the ESP32 GND.

### Don't forget
- `tools/wifi_connect_test/wifi_connect_test.ino` has the real WiFi password
  in it. Blank it before committing.
