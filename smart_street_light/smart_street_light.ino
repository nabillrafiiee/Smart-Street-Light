/*
  Intelligent Street Lighting System - Stage 3 firmware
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
  - WiFi + upload of a full snapshot to Supabase every 5 s
  - Upload runs in its own task on core 0, so a slow network never
    delays vehicle detection or dimming on core 1
  - Fill in secrets.h (copy secrets.example.h) before uploading

  Pin / address map
    Light sensor DO ... GPIO34   (HIGH = dark)
    Rain sensor DO .... GPIO13   (LOW  = rain)
    Rain sensor AO .... GPIO35
    Ultrasonic 1 ...... TRIG 5,  ECHO 18
    Ultrasonic 2 ...... TRIG 16, ECHO 17
    Ultrasonic 3 ...... TRIG 32, ECHO 33
    Lamp 1 ............ GPIO25, INA219 0x40
    Lamp 2 ............ GPIO26, INA219 0x41
    Lamp 3 ............ GPIO27, INA219 0x44
    Lamp B ............ GPIO4,  INA219 0x45
    I2C ............... SDA 21, SCL 22

  Library needed: Adafruit INA219 (Library Manager)
*/

#include <Wire.h>
#include <Adafruit_INA219.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include "secrets.h"   // WIFI_SSID, WIFI_PASSWORD, SUPABASE_URL, SUPABASE_KEY, DEVICE_ID, DEVICE_KEY

// ---------- Pins ----------
const int LIGHT_DO = 34;
const int RAIN_DO  = 13;
const int RAIN_AO  = 35;

const int TRIG[3] = {5, 16, 32};
const int ECHO[3] = {18, 17, 33};

// Index 0-2 = smart lamps 1-3, index 3 = Lamp B (conventional)
const int     LAMP_PIN[4]  = {25, 26, 27, 4};
const uint8_t LAMP_ADDR[4] = {0x40, 0x41, 0x44, 0x45};
const char*   LAMP_NAME[4] = {"Lamp 1", "Lamp 2", "Lamp 3", "Lamp B"};
const int     LAMP_B = 3;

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
const char* faultCode[4] = {"OK", "OK", "OK", "OK"};  // sent to Supabase
uint32_t glitchCount[4] = {0, 0, 0, 0};  // rejected bad readings per sensor

unsigned long lastMeasure = 0;
unsigned long lastPrint = 0;

// ---------- Helpers ----------
long readCm(int trig, int echo) {
  digitalWrite(trig, LOW);  delayMicroseconds(2);
  digitalWrite(trig, HIGH); delayMicroseconds(10);
  digitalWrite(trig, LOW);
  long us = pulseIn(echo, HIGH, 30000);   // 30 ms timeout (~5 m)
  if (us == 0) return -1;                 // nothing detected
  return us * 0.0343 / 2;
}

void setLamp(int i, int percent) {
  lampSetting[i] = percent;
  analogWrite(LAMP_PIN[i], map(percent, 0, 100, 0, 255));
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
void measureLamps(float dtSec) {
  for (int i = 0; i < 4; i++) {
    if (!inaOk[i]) { faultText[i] = "SENSOR MISSING"; faultCode[i] = "SENSOR_MISSING"; continue; }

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
      faultCode[i] = on ? "NO_CURRENT" : "STUCK_ON";
    } else {
      faultText[i] = "OK";
      faultCode[i] = "OK";
    }
  }
}

// ---------- Supabase upload ----------
// The main loop writes a JSON snapshot into pendingPayload every UPLOAD_MS.
// uploadTask (core 0) picks it up and POSTs it. If the network is slow, newer
// snapshots simply replace older ones; the lamps keep running either way.
const unsigned long UPLOAD_MS = 5000;
const size_t PAYLOAD_MAX = 2048;

char pendingPayload[PAYLOAD_MAX];
bool payloadReady = false;
SemaphoreHandle_t payloadLock;
unsigned long lastUpload = 0;

volatile int  lastHttpCode = 0;        // shown in the Serial status
volatile unsigned long uploadsOk = 0;

void buildPayload(char* out, size_t n, bool raining, int rainLevel,
                  double smartWh, double baseWh) {
  int len = snprintf(out, n,
    "{\"uptime_s\":%lu,\"mode\":\"%s\",\"is_night\":%s,\"is_raining\":%s,"
    "\"rain_level\":%d,\"brightness\":%d,\"smart_wh\":%.6f,\"conventional_wh\":%.6f,"
    "\"lanes\":[",
    millis() / 1000UL, mode.c_str(), night ? "true" : "false",
    raining ? "true" : "false", rainLevel, brightness, smartWh, baseWh);

  for (int i = 0; i < 3 && len < (int)n; i++) {
    len += snprintf(out + len, n - len,
      "%s{\"distance_cm\":%ld,\"active\":%s,\"count\":%lu}",
      i ? "," : "", distanceCm[i], laneActive(i) ? "true" : "false",
      (unsigned long)vehicleCount[i]);
  }
  if (len < (int)n) len += snprintf(out + len, n - len, "],\"lamps\":[");
  for (int i = 0; i < 4 && len < (int)n; i++) {
    len += snprintf(out + len, n - len,
      "%s{\"name\":\"%s\",\"setting\":%d,\"current_ma\":%.3f,\"voltage_v\":%.3f,"
      "\"power_mw\":%.3f,\"energy_wh\":%.6f,\"fault\":\"%s\",\"glitches\":%lu}",
      i ? "," : "", LAMP_NAME[i], lampSetting[i], currentMA[i], voltageV[i],
      powerMW[i], energyWh[i], faultCode[i], (unsigned long)glitchCount[i]);
  }
  if (len < (int)n) snprintf(out + len, n - len, "]}");
}

void uploadTask(void*) {
  WiFiClientSecure tls;
  tls.setInsecure();   // prototype: TLS without certificate pinning
  HTTPClient http;
  http.setReuse(true); // keep the connection open between uploads
  http.setTimeout(8000);

  static char body[PAYLOAD_MAX + 160];
  const String endpoint = String(SUPABASE_URL) + "/rest/v1/rpc/ingest_reading";

  for (;;) {
    if (WiFi.status() != WL_CONNECTED) {
      lastHttpCode = -1;
      vTaskDelay(pdMS_TO_TICKS(1000));
      continue;
    }

    bool have = false;
    xSemaphoreTake(payloadLock, portMAX_DELAY);
    if (payloadReady) {
      snprintf(body, sizeof(body),
               "{\"p_device_id\":\"%s\",\"p_key\":\"%s\",\"p\":%s}",
               DEVICE_ID, DEVICE_KEY, pendingPayload);
      payloadReady = false;
      have = true;
    }
    xSemaphoreGive(payloadLock);

    if (!have) { vTaskDelay(pdMS_TO_TICKS(100)); continue; }

    http.begin(tls, endpoint);
    http.addHeader("apikey", SUPABASE_KEY);
    http.addHeader("Content-Type", "application/json");
    int code = http.POST((uint8_t*)body, strlen(body));
    lastHttpCode = code;
    if (code == 200 || code == 204) {
      uploadsOk++;
    } else {
      Serial.printf("Upload failed (%d): %s\n", code,
                    code > 0 ? http.getString().c_str() : http.errorToString(code).c_str());
    }
    http.end();
  }
}

// ---------- Setup ----------
void setup() {
  Serial.begin(115200);
  Wire.begin(21, 22);
  Wire.setClock(100000);       // standard 100 kHz: more reliable over jumper wires

  pinMode(LIGHT_DO, INPUT);
  pinMode(RAIN_DO, INPUT);
  analogSetPinAttenuation(RAIN_AO, ADC_11db);

  for (int i = 0; i < 3; i++) {
    pinMode(TRIG[i], OUTPUT);
    pinMode(ECHO[i], INPUT);
  }

  for (int i = 0; i < 4; i++) {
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

  // WiFi connects in the background; the lamps work without it.
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  payloadLock = xSemaphoreCreateMutex();
  xTaskCreatePinnedToCore(uploadTask, "upload", 16384, nullptr, 1, nullptr, 0);

  Serial.println("Smart street light - stage 3 started");
}

// ---------- Loop ----------
void loop() {
  // 1. Sensors
  updateNight();
  bool raining   = digitalRead(RAIN_DO) == LOW;
  int  rainLevel = analogRead(RAIN_AO);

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

  // 3. Drive lamps
  for (int i = 0; i < 3; i++) setLamp(i, brightness);
  setLamp(LAMP_B, night ? 100 : 0);   // conventional lamp: full on at night

  // 4. Measure current, energy and faults once per second
  unsigned long now = millis();
  if (now - lastMeasure >= 1000) {
    float dt = (now - lastMeasure) / 1000.0;
    lastMeasure = now;
    measureLamps(dt);
  }

  // 5. Hand a snapshot to the upload task every UPLOAD_MS
  if (now - lastUpload >= UPLOAD_MS) {
    lastUpload = now;
    double smartWh = energyWh[0] + energyWh[1] + energyWh[2];
    double baseWh  = energyWh[LAMP_B] * 3.0;
    if (xSemaphoreTake(payloadLock, pdMS_TO_TICKS(20)) == pdTRUE) {
      buildPayload(pendingPayload, PAYLOAD_MAX, raining, rainLevel, smartWh, baseWh);
      payloadReady = true;
      xSemaphoreGive(payloadLock);
    }
  }

  // 6. Print status once per second
  if (now - lastPrint >= 1000) {
    lastPrint = now;

    double smartWh = energyWh[0] + energyWh[1] + energyWh[2];
    double baseWh  = energyWh[LAMP_B] * 3.0;     // 3 conventional lamps for 3 smart lamps

    Serial.println("================================");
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
      Serial.printf("%s (0x%02X): %3d%%  %5.2f mA  %4.2f V  %6.2f mW  %8.4f Wh  %s  [glitches %lu]\n",
                    LAMP_NAME[i], LAMP_ADDR[i], lampSetting[i], currentMA[i],
                    voltageV[i], powerMW[i], energyWh[i], faultText[i].c_str(),
                    (unsigned long)glitchCount[i]);
    }
    Serial.println("--------------------------------");
    Serial.printf("Smart lamps energy  : %.4f Wh\n", smartWh);
    Serial.printf("Conventional energy : %.4f Wh (Lamp B x 3)\n", baseWh);
    if (baseWh > 0.0001) {
      double savingPct = (baseWh - smartWh) / baseWh * 100.0;
      Serial.printf("Energy saving       : %.1f %%\n", savingPct);
    } else {
      Serial.println("Energy saving       : n/a (no night time yet)");
    }
    Serial.printf("CO2 smart           : %.4f g\n", smartWh * CO2_KG_PER_KWH);
    Serial.printf("CO2 conventional    : %.4f g\n", baseWh * CO2_KG_PER_KWH);
    Serial.printf("CO2 saved           : %.4f g\n", (baseWh - smartWh) * CO2_KG_PER_KWH);
    Serial.println("--------------------------------");
    if (WiFi.status() == WL_CONNECTED) {
      Serial.printf("WiFi                : %s (%d dBm)\n",
                    WiFi.localIP().toString().c_str(), WiFi.RSSI());
    } else {
      Serial.println("WiFi                : connecting...");
    }
    Serial.printf("Supabase            : last HTTP %d, %lu uploads ok\n",
                  lastHttpCode, (unsigned long)uploadsOk);
  }
}
