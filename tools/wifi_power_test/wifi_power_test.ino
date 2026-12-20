// WiFi power test: a tiny sketch with no sensors, no lamps and no passwords.
// It only turns the WiFi radio on and scans for networks, which uses the
// same burst of current as connecting. Use it to find out whether the ESP32
// board itself can survive WiFi start-up.
//
// Good result: a list of networks appears every 10 seconds and
// "Boot count" stays the same.
// Bad result: the board restarts right after "Scanning...".

#include <WiFi.h>

RTC_NOINIT_ATTR uint32_t bootCount;   // survives a reset, cleared on power-up

void setup() {
  Serial.begin(115200);
  delay(1000);
  if (esp_reset_reason() == ESP_RST_POWERON) bootCount = 0;
  bootCount++;
  Serial.println();
  Serial.printf("WiFi power test. Boot count: %lu  Reset reason: %d\n",
                (unsigned long)bootCount, (int)esp_reset_reason());
  WiFi.mode(WIFI_STA);
  WiFi.disconnect();
}

void loop() {
  Serial.println("Scanning...");
  int n = WiFi.scanNetworks();
  Serial.printf("Found %d networks:\n", n);
  for (int i = 0; i < n; i++) {
    Serial.printf("  %-32s %4d dBm  channel %d\n",
                  WiFi.SSID(i).c_str(), WiFi.RSSI(i), WiFi.channel(i));
  }
  WiFi.scanDelete();
  Serial.println("Scan OK. Next scan in 10 s.");
  delay(10000);
}
