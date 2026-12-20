# What to do next (ESP32 WiFi reset problem)

## Where we are
- The ESP32 restarts ("Brownout detector was triggered") the moment WiFi turns on.
- It happens even with the tiny test sketch (`wifi_power_test.ino`), with no
  sensors or lamps, on USB only AND on USB + 12 V adapter.
- So the code is fine. The problem is the ESP32 board's 3.3 V power
  (most likely its small 3.3 V regulator).

## Step 1: Borrow the capacitor (470 µF, 16 V) from the lamp circuit
1. Unplug USB and the 12 V adapter. Wait about 1 minute.
2. Remove the capacitor from the lamp rail (lamps are not connected for this test).

## Step 2: Put the capacitor on 3V3 and GND
- On the 30-pin ESP32 board (chip at top, USB at bottom), the RIGHT side,
  bottom two pins: **GND** (second last) and **3V3** (last, closest to USB).
- Check the printed labels on your board first. Do NOT use VIN/GND on the left side.
- **Long leg (+) -> 3V3**
- **Short leg with the stripe (-) -> GND**
- Use the expansion board's sockets/pins labelled 3V3 and GND, or 2 short jumper wires.
- Make sure the legs don't touch each other or any other pin. Check twice.

## Step 3: Run the test
1. Plug in USB only.
2. Arduino IDE: the board should still have `wifi_power_test.ino` on it
   (if not, upload it from `tools/wifi_power_test/`).
3. Open Serial Monitor at **115200** and press **EN**.
4. Wait 30 seconds. Copy the output and send it to Claude.

## Step 4: Read the result
- **See `Scanning...` then `Found X networks:` and Boot count stays the same**
  -> FIXED. Tell Claude. Next: upload the main firmware
  (`smart_street_light.ino`) and check that it connects to WiFi and uploads to Supabase.
- **Still `Brownout detector was triggered`**
  -> The ESP32 board is faulty. Buy a new **ESP32 DevKit V1 (30-pin)**,
  ideally with **female pin headers** so it can be plugged in, not soldered.
  The code, pins and `secrets.h` stay the same - just upload again.

## Things to buy
- 1x capacitor **470-1000 µF, 10 V or higher** -> permanent on ESP32 3V3/GND
- 1x capacitor **470-1000 µF, 25 V** -> lamp rail (to replace the borrowed one)
- (Optional) 1x **100 nF ceramic** capacitor -> also on 3V3/GND
- (Optional) a cheap **multimeter** -> very useful for checking voltages
- (If test fails) new **ESP32 DevKit V1 30-pin** + female pin headers

## Remember
- Put a capacitor back on the lamp rail before connecting the lamps again.
- Don't launch the Flutter app yet - WiFi + Supabase upload first.
