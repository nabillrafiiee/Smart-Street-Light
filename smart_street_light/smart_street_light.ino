/*
  Intelligent Street Lighting System - Stage 2 firmware
  ESP32 DevKit V1 + expansion board

  Stage 1 (kept):
  - Day/night detection (light sensor DO)
  - Rain detection (rain sensor DO + AO)
  - 3-lane vehicle detection and counting (HC-SR04P x3)
  - Adaptive dimming of 3 smart lamps (PWM through NPN transistors)
  - Lamp B = conventional lamp, 100% whenever it is night

  Stage 2 (new):
  - Current, voltage and power of every lamp (INA219 x4)
  - Fault detection: lamp ON but no current (open / burnt out),
                     lamp OFF but current flowing (stuck on)
  - Energy used (Wh) per lamp since start-up
  - Energy saving % of the smart lamps vs conventional lamps
  - CO2 emitted and saved (Peninsular Malaysia grid factor 0.740 kg/kWh)

  Stage 3 (new):
  - Connects to WiFi (keeps trying in the background; lamps work without WiFi)
  - Sends a reading to Supabase every 5 s (rpc/ingest_reading) for the Flutter app

  BEFORE UPLOADING: WiFi name/password and keys go in secrets.h (copy
  secrets.example.h). The WiFi must be 2.4 GHz.

  Pin / address map
    Light sensor DO ... GPIO34   (HIGH = dark)
    Rain sensor DO .... GPIO13   (LOW  = rain)
    Rain sensor AO .... GPIO35
    Ultrasonic 1 ...... TRIG 5,  ECHO 18
    Ultrasonic 2 ...... TRIG 16, ECHO 17
    Ultrasonic 3 ...... TRIG 22, ECHO 21
    Lamp 1 ............ GPIO25, INA219 0x40
    Lamp 2 ............ GPIO26, INA219 0x41
    Lamp 3 ............ GPIO27, INA219 0x44
    Lamp B ............ GPIO4,  INA219 0x45
    I2C ............... SDA 19, SCL 23

  Library needed: Adafruit INA219 (Library Manager)
*/

#include <Wire.h>
#include <Adafruit_INA219.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include "soc/soc.h"
#include "soc/rtc_cntl_reg.h"
#include "secrets.h"   // WIFI_SSID, WIFI_PASSWORD, SUPABASE_URL, SUPABASE_KEY, DEVICE_ID, DEVICE_KEY

// LAST RESORT, FOR TESTING ONLY: true = switch off the brownout detector.
// The board then keeps running on a weak supply instead of resetting, which
// can cause random crashes or flash corruption. Fix the power instead.
const bool DISABLE_BROWNOUT = false;

// false = WiFi and Supabase upload are switched off completely. Use this to
// test only the sensors and lamps. Set back to true when WiFi works.
const bool ENABLE_WIFI = false;

const unsigned long UPLOAD_MS       = 5000;   // send a reading every 5 s (never faster)
const unsigned long WIFI_RETRY_MS   = 10000;  // try WiFi again every 10 s if not connected
const unsigned long POWER_SETTLE_MS = 1500;   // wait this long before the WiFi radio starts
const unsigned long LAMPS_WAIT_MS   = 10000;  // lamps stay OFF until WiFi connects or this passes
const int           HTTP_TIMEOUT_MS = 4000;

// ---------- Pins ----------
const int LIGHT_DO = 34;
const int RAIN_DO  = 13;
const int RAIN_AO  = 35;

const int TRIG[3] = {5, 16, 22};
const int ECHO[3] = {18, 17, 21};

// Index 0-2 = smart lamps 1-3, index 3 = Lamp B (conventional)
const int     LAMP_PIN[4]  = {25, 26, 27, 4};
const uint8_t LAMP_ADDR[4] = {0x40, 0x41, 0x44, 0x45};
const char*   LAMP_NAME[4] = {"Lamp 1", "Lamp 2", "Lamp 3", "Lamp B"};
const int     LAMP_B = 3;

// Lamp B (conventional lamp) is not fitted right now. Set to true when it is back.
// While false, the conventional energy is estimated: 3 lamps at full power all night.
const bool LAMP_B_INSTALLED = false;
const float LAMP_FULL_POWER_MW_DEFAULT = 30.0;  // starting guess, replaced by a measured value
float fullPowerMW = LAMP_FULL_POWER_MW_DEFAULT; // power of one smart lamp at 100%
bool  fullPowerMeasured = false;
double baselineEstWh = 0;                        // estimated conventional energy

Adafruit_INA219 ina[4] = {Adafruit_INA219(0x40), Adafruit_INA219(0x41),
                          Adafruit_INA219(0x44), Adafruit_INA219(0x45)};
bool inaOk[4] = {false, false, false, false};

// ---------- Settings (tune these) ----------
const int   VEHICLE_CM       = 20;    // object closer than this = vehicle in lane
const int   HITS_TO_CONFIRM  = 2;     // readings in a row needed to count a vehicle
const unsigned long REARM_MS = 500;   // lane must be clear this long before next count
const unsigned long HOLD_MS  = 3000;  // keep lane "active" this long after the vehicle leaves
const unsigned long LIGHT_STABLE_MS = 2000; // day/night must be stable this long before switching

// Brightness levels (%) from the report
const int B_OFF    = 0;
const int B_LOW    = 30;   // night, no traffic
const int B_MEDIUM = 60;   // night, 1 lane active
const int B_HIGH   = 80;   // night, 2 lanes active
const int B_FULL   = 100;  // night, 3 lanes active, or any rain

// Fault detection
const float FAULT_NO_CURRENT_MA = 0.20;  // lamp ON but below this = open / burnt out
const float FAULT_STUCK_ON_MA   = 0.50;  // lamp OFF but above this = stuck on
const int   FAULT_CONFIRM_SEC   = 3;     // must persist this many seconds
const float MAX_VALID_MA        = 20.0;  // your LEDs draw ~2.5 mA; anything above this is a bad read

// CO2: Energy Commission of Malaysia, Peninsular grid 2024 (provisional)
const float CO2_KG_PER_KWH = 0.740;      // = 0.740 g per Wh

// ---------- State ----------
bool     present[3]    = {false, false, false};
int      hits[3]       = {0, 0, 0};
unsigned long lastSeen[3]  = {0, 0, 0};
unsigned long lastClear[3] = {0, 0, 0};
uint32_t vehicleCount[3]   = {0, 0, 0};
long     distanceCm[3]     = {-1, -1, -1};

bool night = false;
bool rawDarkPrev = false;
unsigned long darkChangedAt = 0;

int  brightness = 0;      // smart lamps %
int  lampSetting[4] = {0, 0, 0, 0};  // % each lamp is told to be
String mode = "";

float currentMA[4] = {0, 0, 0, 0};
float voltageV[4]  = {0, 0, 0, 0};
float powerMW[4]   = {0, 0, 0, 0};
double energyWh[4] = {0, 0, 0, 0};
int   faultSec[4]  = {0, 0, 0, 0};
String faultText[4] = {"OK", "OK", "OK", "OK"};
uint32_t glitchCount[4] = {0, 0, 0, 0};  // rejected bad readings per sensor

unsigned long lastMeasure = 0;
unsigned long lastPrint = 0;
unsigned long lastUpload = 0;
unsigned long lastWifiTry = 0;
bool     wasConnected = false;
bool     lampsAllowed = false;   // false = keep lamps OFF while WiFi starts up
bool     rainingNow = false;
int      rainLevelNow = 0;
int      lastHttpCode = 0;
uint32_t uploadsOk = 0, uploadsFail = 0;

WiFiClientSecure tls;

// ---------- Helpers ----------
long readCm(int trig, int echo) {
  digitalWrite(trig, LOW);  delayMicroseconds(2);
  digitalWrite(trig, HIGH); delayMicroseconds(10);
  digitalWrite(trig, LOW);
  long us = pulseIn(echo, HIGH, 30000);   // 30 ms timeout (~5 m)
  if (us == 0) return -1;                 // nothing detected
  return us * 0.0343 / 2;
}

// 0% = PWM is switched off and the pin is held LOW, so the lamp is fully
// off (no faint glow). Any other value = PWM dimming.
bool lampPwmOn[4] = {false, false, false, false};

void setLamp(int i, int percent) {
  lampSetting[i] = percent;
  int pin = LAMP_PIN[i];
  if (percent <= 0) {
    if (lampPwmOn[i]) { ledcDetach(pin); lampPwmOn[i] = false; }
    pinMode(pin, OUTPUT);
    digitalWrite(pin, LOW);
  } else {
    analogWrite(pin, map(percent, 0, 100, 0, 255));
    lampPwmOn[i] = true;
  }
}

// INA219 config: 16 V range, +/-40 mV shunt, 128-sample averaging on
// bus and shunt, continuous. Averaging smooths out the PWM dimming.
void setAveraging(uint8_t addr) {
  const uint16_t cfg = 0x07FF;
  Wire.beginTransmission(addr);
  Wire.write(0x00);              // config register
  Wire.write(cfg >> 8);
  Wire.write(cfg & 0xFF);
  Wire.endTransmission();
}

void updateLane(int i) {
  long d = readCm(TRIG[i], ECHO[i]);
  distanceCm[i] = d;
  bool near = (d > 0 && d < VEHICLE_CM);
  unsigned long now = millis();

  if (near) {
    hits[i]++;
    lastSeen[i] = now;
    lastClear[i] = now;
    if (!present[i] && hits[i] >= HITS_TO_CONFIRM) {
      present[i] = true;
      vehicleCount[i]++;
    }
  } else {
    hits[i] = 0;
    if (present[i] && now - lastClear[i] > REARM_MS) {
      present[i] = false;
    }
  }
}

bool laneActive(int i) {
  return present[i] || (lastSeen[i] != 0 && millis() - lastSeen[i] < HOLD_MS);
}

void updateNight() {
  bool rawDark = digitalRead(LIGHT_DO) == HIGH;
  unsigned long now = millis();
  if (rawDark != rawDarkPrev) {
    rawDarkPrev = rawDark;
    darkChangedAt = now;
  }
  if (rawDark != night && now - darkChangedAt > LIGHT_STABLE_MS) {
    night = rawDark;
  }
}

// Read every INA219, add up energy and check faults. Called once per second.
// A smart lamp without its INA219 (board unplugged) copies the readings of a
// smart lamp that has one, because all smart lamps run at the same brightness.
void measureLamps(float dtSec) {
  for (int i = 0; i < 4; i++) {
    if (i == LAMP_B && !LAMP_B_INSTALLED) { faultText[i] = "NOT INSTALLED"; continue; }
    if (!inaOk[i]) { faultText[i] = "NO SENSOR"; continue; }

    float shuntV = ina[i].getShuntVoltage_mV() / 1000.0;
    float busV   = ina[i].getBusVoltage_V();

    // Read current up to 3 times and keep the first sensible value.
    // A bad I2C read can return a fake value such as 51.20 mA.
    float mA = 0;
    bool  good = false;
    for (int t = 0; t < 3; t++) {
      float r = ina[i].getCurrent_mA();
      if (r <= MAX_VALID_MA && r >= -MAX_VALID_MA) { mA = r; good = true; break; }
      delay(2);
    }
    if (!good) {                              // all 3 reads were glitches
      glitchCount[i]++;
      continue;                               // keep last good values, skip this second
    }
    if (mA < 0) mA = 0;                       // ignore tiny negative noise

    currentMA[i] = mA;
    voltageV[i]  = busV + shuntV;             // supply-side voltage
    powerMW[i]   = voltageV[i] * mA;          // V x mA = mW
    energyWh[i] += powerMW[i] * dtSec / 3600.0 / 1000.0;

    // Fault check
    bool on = lampSetting[i] > 0;
    bool bad = (on && mA < FAULT_NO_CURRENT_MA) || (!on && mA > FAULT_STUCK_ON_MA);
    faultSec[i] = bad ? faultSec[i] + 1 : 0;

    if (faultSec[i] >= FAULT_CONFIRM_SEC) {
      faultText[i] = on ? "FAULT: NO CURRENT (open / burnt out)"
                        : "FAULT: STUCK ON";
    } else {
      faultText[i] = "OK";
    }
  }

  // Estimate smart lamps that have no sensor from one that does
  int ref = -1;
  for (int i = 0; i < 3; i++) if (inaOk[i]) { ref = i; break; }
  if (ref >= 0) {
    for (int i = 0; i < 3; i++) {
      if (inaOk[i]) continue;
      currentMA[i] = currentMA[ref];
      voltageV[i]  = voltageV[ref];
      powerMW[i]   = powerMW[ref];
      energyWh[i] += powerMW[ref] * dtSec / 3600.0 / 1000.0;
      faultText[i] = "NO SENSOR (estimated from " + String(LAMP_NAME[ref]) + ")";
    }

    // Learn one lamp's full power whenever the smart lamps run at 100%
    if (brightness == 100 && faultText[ref] == "OK" && powerMW[ref] > 0.5) {
      fullPowerMW = fullPowerMeasured ? 0.8 * fullPowerMW + 0.2 * powerMW[ref]
                                      : powerMW[ref];
      fullPowerMeasured = true;
    }
  }

  // No Lamp B: a conventional lamp would run at full power all night
  if (!LAMP_B_INSTALLED && night) {
    baselineEstWh += 3.0 * fullPowerMW * dtSec / 3600.0 / 1000.0;
  }
}

// ---------- WiFi ----------
// Starts ONE connection attempt and returns straight away (never waits).
// Low TX power + modem sleep keep the radio's current spikes small.
void startWifi() {
  WiFi.disconnect();
  WiFi.setSleep(true);                  // modem sleep: lower peak current
  WiFi.setTxPower(WIFI_POWER_8_5dBm);   // before begin...
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  WiFi.setTxPower(WIFI_POWER_8_5dBm);   // ...and again right after
  lastWifiTry = millis();
}

// Non-blocking: called every loop, never waits
void keepWifi() {
  bool connected = WiFi.status() == WL_CONNECTED;
  if (connected && !wasConnected) {
    Serial.printf("WiFi: CONNECTED IP %s (%d dBm)\n",
                  WiFi.localIP().toString().c_str(), WiFi.RSSI());
  }
  if (!connected && wasConnected) Serial.println("WiFi: connection lost");
  wasConnected = connected;

  if (!connected && millis() - lastWifiTry >= WIFI_RETRY_MS) {
    Serial.println("WiFi: not connected, retrying");
    startWifi();
  }

  // Lamps may turn on once WiFi is up, or after LAMPS_WAIT_MS without it
  if (!lampsAllowed && (connected || millis() >= LAMPS_WAIT_MS)) {
    lampsAllowed = true;
    Serial.println(connected ? "Lamps: ON (WiFi connected)"
                             : "Lamps: ON (no WiFi yet, lamps work without it)");
  }
}

// Short fault names for the app
const char* faultCode(int i) {
  const String& f = faultText[i];
  if (f == "OK") return "OK";
  if (f.startsWith("FAULT: NO CURRENT")) return "NO_CURRENT";
  if (f.startsWith("FAULT: STUCK ON"))   return "STUCK_ON";
  if (f.startsWith("NO SENSOR ("))       return "OK";          // estimated, still working
  if (f == "NO SENSOR")                  return "NO_SENSOR";
  return "OK";
}

// Build the JSON the database expects and send it
void uploadReading() {
  double smartWh = energyWh[0] + energyWh[1] + energyWh[2];
  double baseWh  = LAMP_B_INSTALLED ? energyWh[LAMP_B] * 3.0 : baselineEstWh;

  String p;
  p.reserve(1400);
  p += "{\"p_device_id\":\""; p += DEVICE_ID;
  p += "\",\"p_key\":\"";     p += DEVICE_KEY;
  p += "\",\"p\":{";
  p += "\"uptime_s\":" + String(millis() / 1000);
  p += ",\"mode\":\"" + mode + "\"";
  p += ",\"is_night\":";   p += night ? "true" : "false";
  p += ",\"is_raining\":"; p += rainingNow ? "true" : "false";
  p += ",\"rain_level\":" + String(rainLevelNow);
  p += ",\"brightness\":" + String(brightness);
  p += ",\"simulated\":false";

  p += ",\"lanes\":[";
  for (int i = 0; i < 3; i++) {
    if (i) p += ",";
    p += "{\"count\":" + String(vehicleCount[i]);
    p += ",\"active\":"; p += laneActive(i) ? "true" : "false";
    p += ",\"distance_cm\":" + String(distanceCm[i]) + "}";
  }
  p += "]";

  // lamps[0..2] = smart lamps, lamps[3] = Lamp B (conventional reference)
  p += ",\"lamps\":[";
  char buf[260];
  for (int i = 0; i < 4; i++) {
    if (i) p += ",";
    if (i == LAMP_B && !LAMP_B_INSTALLED) {
      // No real Lamp B: send an estimate (one lamp at full power while it is night)
      float estMW = night ? fullPowerMW : 0;
      snprintf(buf, sizeof(buf),
        "{\"name\":\"Lamp B\",\"fault\":\"OK\",\"setting\":%d,\"glitches\":0,"
        "\"power_mw\":%.3f,\"energy_wh\":%.6f,\"voltage_v\":0,\"current_ma\":0,\"estimated\":true}",
        night ? 100 : 0, estMW, baselineEstWh / 3.0);
    } else {
      snprintf(buf, sizeof(buf),
        "{\"name\":\"%s\",\"fault\":\"%s\",\"setting\":%d,\"glitches\":%lu,"
        "\"power_mw\":%.3f,\"energy_wh\":%.6f,\"voltage_v\":%.3f,\"current_ma\":%.3f}",
        LAMP_NAME[i], faultCode(i), lampSetting[i], (unsigned long)glitchCount[i],
        powerMW[i], energyWh[i], voltageV[i], currentMA[i]);
    }
    p += buf;
  }
  p += "]";

  snprintf(buf, sizeof(buf), ",\"smart_wh\":%.6f,\"conventional_wh\":%.6f}}", smartWh, baseWh);
  p += buf;

  HTTPClient http;
  http.setConnectTimeout(HTTP_TIMEOUT_MS);
  http.setTimeout(HTTP_TIMEOUT_MS);
  String url = String(SUPABASE_URL) + "/rest/v1/rpc/ingest_reading";
  if (!http.begin(tls, url)) { lastHttpCode = -1; uploadsFail++; return; }
  http.addHeader("Content-Type", "application/json");
  http.addHeader("apikey", SUPABASE_KEY);
  lastHttpCode = http.POST(p);
  if (lastHttpCode == 200 || lastHttpCode == 204) {
    uploadsOk++;
    Serial.printf("Upload: OK (code %d)\n", lastHttpCode);
  } else {
    uploadsFail++;
    Serial.printf("Upload: FAILED (code %d): %s\n", lastHttpCode,
                  lastHttpCode > 0 ? http.getString().c_str()
                                   : http.errorToString(lastHttpCode).c_str());
    if (lastHttpCode == 401 || lastHttpCode == 403 || lastHttpCode == 400)
      Serial.println("  -> check DEVICE_KEY (wrong key = 'unknown device or wrong key')");
  }
  http.end();
}

// ---------- Serial commands ----------
// Type in Serial Monitor (set line ending to "Newline"):
//   off      = all lamps OFF, whatever the sensors say
//   on       = all lamps 100%
//   0 - 100  = all lamps at that brightness (%)
//   auto     = back to normal (sensors decide)
//   help     = show this list
int manualBrightness = -1;   // -1 = auto, 0-100 = forced by a command

void printHelp() {
  Serial.println("Commands: off | on | 0-100 | auto | help");
}

void handleSerial() {
  static String line;
  while (Serial.available()) {
    char c = Serial.read();
    if (c != '\n' && c != '\r') {
      if (line.length() < 20) line += c;
      continue;
    }
    line.trim();
    line.toLowerCase();
    if (line.length() == 0) continue;

    if (line == "off")       manualBrightness = 0;
    else if (line == "on")   manualBrightness = 100;
    else if (line == "auto") manualBrightness = -1;
    else if (line == "help") printHelp();
    else if (isDigit(line[0]) && line.toInt() >= 0 && line.toInt() <= 100)
                             manualBrightness = line.toInt();
    else { Serial.printf("Unknown command \"%s\". ", line.c_str()); printHelp(); }

    if (line != "help") {
      if (manualBrightness < 0) Serial.println(">> Lamps: AUTO (sensors decide)");
      else Serial.printf(">> Lamps: MANUAL %d%%\n", manualBrightness);
    }
    line = "";
  }
}

// ---------- Setup ----------
void setup() {
  if (DISABLE_BROWNOUT) WRITE_PERI_REG(RTC_CNTL_BROWN_OUT_REG, 0);
  Serial.begin(115200);
  Wire.begin(19, 23);   // SDA = D19, SCL = D23 (D21/D22 now used by ultrasonic 3)
  Wire.setClock(100000);       // standard 100 kHz: more reliable over jumper wires

  pinMode(LIGHT_DO, INPUT);
  pinMode(RAIN_DO, INPUT);
  analogSetPinAttenuation(RAIN_AO, ADC_11db);

  for (int i = 0; i < 3; i++) {
    pinMode(TRIG[i], OUTPUT);
    pinMode(ECHO[i], INPUT);
  }

  for (int i = 0; i < 4; i++) {
    if (i == LAMP_B && !LAMP_B_INSTALLED) {
      inaOk[i] = false;
      Serial.println("Lamp B not installed (conventional energy will be estimated)");
      continue;
    }
    pinMode(LAMP_PIN[i], OUTPUT);
    setLamp(i, 0);
    inaOk[i] = ina[i].begin();
    if (inaOk[i]) {
      ina[i].setCalibration_16V_400mA();
      setAveraging(LAMP_ADDR[i]);
      Serial.printf("%s INA219 found at 0x%02X\n", LAMP_NAME[i], LAMP_ADDR[i]);
    } else {
      Serial.printf("%s INA219 NOT found at 0x%02X\n", LAMP_NAME[i], LAMP_ADDR[i]);
    }
  }

  night = rawDarkPrev = (digitalRead(LIGHT_DO) == HIGH);
  lastMeasure = millis();
  printHelp();

  if (!ENABLE_WIFI) {
    WiFi.mode(WIFI_OFF);            // radio stays off: sensors and lamps only
    lampsAllowed = true;
    Serial.println("WiFi: OFF (sensors and lamps test mode)");
    Serial.println("Smart street light started (no WiFi)");
    return;
  }

  // Let the power settle before the WiFi radio starts (it pulls a big burst
  // of current). The lamps are still OFF here.
  delay(POWER_SETTLE_MS);
  Serial.println("WiFi: starting");
  WiFi.mode(WIFI_STA);
  WiFi.setSleep(true);
  WiFi.setTxPower(WIFI_POWER_8_5dBm);
  WiFi.setAutoReconnect(false);   // we retry ourselves every 10 s (keepWifi)
  tls.setInsecure();              // skip certificate check (fine for a student demo)
  startWifi();

  Serial.println("Smart street light - stage 3 (WiFi + Supabase) started");
}

// ---------- Loop ----------
void loop() {
  // 1. Sensors
  handleSerial();
  if (ENABLE_WIFI) keepWifi();
  updateNight();
  bool raining   = digitalRead(RAIN_DO) == LOW;
  int  rainLevel = analogRead(RAIN_AO);
  rainingNow   = raining;
  rainLevelNow = rainLevel;

  for (int i = 0; i < 3; i++) {
    updateLane(i);
    delay(30);                 // gap so sensors don't hear each other's echo
  }

  int activeLanes = 0;
  for (int i = 0; i < 3; i++) if (laneActive(i)) activeLanes++;

  // 2. Decide brightness (same rules as the report)
  if (!night && !raining)      { brightness = B_OFF;    mode = "DAY - NO RAIN"; }
  else if (!night && raining)  { brightness = B_FULL;   mode = "DAY + RAIN"; }
  else if (night && raining)   { brightness = B_FULL;   mode = "NIGHT + RAIN"; }
  else if (activeLanes == 0)   { brightness = B_LOW;    mode = "NIGHT - LOW TRAFFIC"; }
  else if (activeLanes == 1)   { brightness = B_MEDIUM; mode = "NIGHT - MEDIUM TRAFFIC"; }
  else if (activeLanes == 2)   { brightness = B_HIGH;   mode = "NIGHT - HIGH TRAFFIC"; }
  else                         { brightness = B_FULL;   mode = "NIGHT - VERY HIGH TRAFFIC"; }

  // 3. Drive lamps (kept OFF until WiFi connects or 10 s pass, so the WiFi
  //    start-up current and the lamp current don't hit the supply together)
  if (!lampsAllowed) brightness = 0;
  if (manualBrightness >= 0) {   // a Serial command overrides the sensors
    brightness = manualBrightness;
    mode = "MANUAL " + String(manualBrightness) + "% (type auto to go back)";
  }
  for (int i = 0; i < 3; i++) setLamp(i, brightness);
  if (LAMP_B_INSTALLED)          // conventional lamp: full on at night
    setLamp(LAMP_B, manualBrightness >= 0 ? manualBrightness : (night ? 100 : 0));

  // 4. Measure current, energy and faults once per second
  unsigned long now = millis();
  if (now - lastMeasure >= 1000) {
    float dt = (now - lastMeasure) / 1000.0;
    lastMeasure = now;
    measureLamps(dt);
  }

  // 5. Send to Supabase every 5 s (only when WiFi is up)
  if (ENABLE_WIFI && WiFi.status() == WL_CONNECTED && now - lastUpload >= UPLOAD_MS) {
    lastUpload = now;
    uploadReading();
    now = millis();
  }

  // 6. Print status once per second
  if (now - lastPrint >= 1000) {
    lastPrint = now;

    double smartWh = energyWh[0] + energyWh[1] + energyWh[2];
    double baseWh  = LAMP_B_INSTALLED ? energyWh[LAMP_B] * 3.0   // 3 conventional lamps for 3 smart lamps
                                      : baselineEstWh;

    Serial.println("================================");
    if (!ENABLE_WIFI)
      Serial.println("WiFi        : OFF (test mode)");
    else if (WiFi.status() == WL_CONNECTED)
      Serial.printf("WiFi        : CONNECTED (%d dBm)  uploads ok=%lu fail=%lu  last code %d\n",
                    WiFi.RSSI(), (unsigned long)uploadsOk, (unsigned long)uploadsFail, lastHttpCode);
    else
      Serial.printf("WiFi        : NOT connected (trying \"%s\")\n", WIFI_SSID);
    Serial.printf("Mode        : %s\n", mode.c_str());
    Serial.printf("Light       : %s\n", night ? "NIGHT" : "DAY");
    Serial.printf("Rain        : %s (level %d)\n", raining ? "YES" : "NO", rainLevel);
    for (int i = 0; i < 3; i++) {
      Serial.printf("Lane %d      : %4ld cm  %s  count=%lu\n", i + 1, distanceCm[i],
                    laneActive(i) ? "ACTIVE" : "      ", (unsigned long)vehicleCount[i]);
    }
    Serial.printf("Total cars  : %lu\n",
                  (unsigned long)(vehicleCount[0] + vehicleCount[1] + vehicleCount[2]));
    Serial.println("--------------------------------");
    for (int i = 0; i < 4; i++) {
      if (i == LAMP_B && !LAMP_B_INSTALLED) continue;
      Serial.printf("%s (0x%02X): %3d%%  %5.2f mA  %4.2f V  %6.2f mW  %8.4f Wh  %s  [glitches %lu]\n",
                    LAMP_NAME[i], LAMP_ADDR[i], lampSetting[i], currentMA[i],
                    voltageV[i], powerMW[i], energyWh[i], faultText[i].c_str(),
                    (unsigned long)glitchCount[i]);
    }
    Serial.println("--------------------------------");
    Serial.printf("Smart lamps energy  : %.4f Wh\n", smartWh);
    if (LAMP_B_INSTALLED) {
      Serial.printf("Conventional energy : %.4f Wh (Lamp B x 3)\n", baseWh);
    } else {
      Serial.printf("Conventional energy : %.4f Wh (estimated: 3 x %.2f mW all night%s)\n",
                    baseWh, fullPowerMW, fullPowerMeasured ? "" : ", not yet measured");
    }
    if (baseWh > 0.0001) {
      double savingPct = (baseWh - smartWh) / baseWh * 100.0;
      Serial.printf("Energy saving       : %.1f %%\n", savingPct);
    } else {
      Serial.println("Energy saving       : n/a (no night time yet)");
    }
    Serial.printf("CO2 smart           : %.4f g\n", smartWh * CO2_KG_PER_KWH);
    Serial.printf("CO2 conventional    : %.4f g\n", baseWh * CO2_KG_PER_KWH);
    Serial.printf("CO2 saved           : %.4f g\n", (baseWh - smartWh) * CO2_KG_PER_KWH);
  }
}