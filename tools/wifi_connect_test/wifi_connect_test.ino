// WiFi connect test: only WiFi, no sensors, no lamps, no Supabase.
// 1. Put your WiFi name and password below (must be 2.4 GHz).
// 2. Upload, open Serial Monitor at 115200, press EN.
// Good: "CONNECTED" with an IP address, and Boot count stays at 1.
// Bad:  "Brownout detector was triggered" and Boot count keeps going up.

#include <WiFi.h>

const char* WIFI_SSID     = "Notyourwifi";
const char* WIFI_PASSWORD = "C1@1010...";

RTC_NOINIT_ATTR uint32_t bootCount;   // survives a reset, cleared on power-up

void setup() {
  Serial.begin(115200);
  delay(1000);

  if (esp_reset_reason() == ESP_RST_POWERON) bootCount = 0;
  bootCount++;
  Serial.println();
  Serial.printf("WiFi connect test. Boot count: %lu  Reset reason: %d\n",
                (unsigned long)bootCount, (int)esp_reset_reason());

  Serial.printf("Connecting to \"%s\"...\n", WIFI_SSID);
  WiFi.mode(WIFI_STA);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
}

void loop() {
  static bool wasConnected = false;
  bool connected = WiFi.status() == WL_CONNECTED;

  if (connected && !wasConnected) {
    Serial.printf("CONNECTED  IP %s  signal %d dBm\n",
                  WiFi.localIP().toString().c_str(), WiFi.RSSI());
  } else if (connected) {
    Serial.printf("Still connected, signal %d dBm\n", WiFi.RSSI());
  } else {
    Serial.printf("Not connected yet (status %d)\n", (int)WiFi.status());
  }
  wasConnected = connected;

  delay(2000);
}
