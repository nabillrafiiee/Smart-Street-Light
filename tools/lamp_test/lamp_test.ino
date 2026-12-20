// Lamp test: only the lamps. No sensors, no WiFi.
// Plays light patterns and takes commands from Serial Monitor.
//
// 1. Upload, open Serial Monitor at 115200, line ending "Newline".
// 2. Type a command and press Enter (type "help" for the list).
//
// Lamp pins (same as the main firmware):
//   Lamp 1 = D25, Lamp 2 = D26, Lamp 3 = D27, Lamp B = D4 (if fitted)

const bool LAMP_B_INSTALLED = false;   // true = Lamp B on D4 is also tested

const int LAMP_PIN[4] = {25, 26, 27, 4};
const int NUM_LAMPS   = LAMP_B_INSTALLED ? 4 : 3;

enum Pattern { STATIC, BLINK, CHASE, FADE, STEPS, KNIGHT };
const char* PATTERN_NAME[] = {"static", "blink", "chase", "fade", "steps", "knight"};

Pattern pattern = CHASE;            // starts with a chase so you can see it works
unsigned long speedMs = 300;        // pattern step time
int  level[4]    = {0, 0, 0, 0};    // % each lamp is set to
bool pwmOn[4]    = {false, false, false, false};
unsigned long lastStep = 0;
int  stepNo = 0;

// ---------- Lamp output ----------
// 0% = PWM off and pin held LOW (fully off). Otherwise PWM dimming.
void setLamp(int i, int percent) {
  percent = constrain(percent, 0, 100);
  level[i] = percent;
  int pin = LAMP_PIN[i];
  if (percent == 0) {
    if (pwmOn[i]) { ledcDetach(pin); pwmOn[i] = false; }
    pinMode(pin, OUTPUT);
    digitalWrite(pin, LOW);
  } else {
    analogWrite(pin, map(percent, 0, 100, 0, 255));
    pwmOn[i] = true;
  }
}

void setAll(int percent) {
  for (int i = 0; i < NUM_LAMPS; i++) setLamp(i, percent);
}

void printLevels() {
  Serial.print("Lamps:");
  for (int i = 0; i < NUM_LAMPS; i++) {
    if (i == 3) Serial.printf("  B=%3d%%", level[i]);
    else        Serial.printf("  %d=%3d%%", i + 1, level[i]);
  }
  Serial.println();
}

void startPattern(Pattern p) {
  pattern = p;
  stepNo = 0;
  lastStep = 0;              // run the first step straight away
  Serial.printf(">> Pattern: %s (speed %lu ms)\n", PATTERN_NAME[p], speedMs);
}

// ---------- Patterns (non-blocking: one step each time speedMs passes) ----------
void runPattern() {
  if (pattern == STATIC) return;
  unsigned long now = millis();
  unsigned long wait = (pattern == FADE) ? speedMs / 10 : speedMs;   // fade needs small steps
  if (lastStep != 0 && now - lastStep < max(wait, 5UL)) return;
  lastStep = now;

  switch (pattern) {
    case BLINK:                                   // all on, all off
      setAll(stepNo % 2 == 0 ? 100 : 0);
      break;

    case CHASE:                                   // one lamp at a time: 1 -> 2 -> 3
      for (int i = 0; i < NUM_LAMPS; i++) setLamp(i, i == stepNo % NUM_LAMPS ? 100 : 0);
      break;

    case KNIGHT: {                                // 1 -> 2 -> 3 -> 2 -> 1 ...
      int span = NUM_LAMPS * 2 - 2;
      int pos = stepNo % span;
      if (pos >= NUM_LAMPS) pos = span - pos;
      for (int i = 0; i < NUM_LAMPS; i++) setLamp(i, i == pos ? 100 : 0);
      break;
    }

    case FADE: {                                  // all lamps dim up and down smoothly
      int pos = stepNo % 40;                      // 0..39
      int pct = pos <= 20 ? pos * 5 : (40 - pos) * 5;
      setAll(pct);
      break;
    }

    case STEPS: {                                 // the system's brightness levels
      const int lv[] = {0, 30, 60, 80, 100};
      int pct = lv[stepNo % 5];
      setAll(pct);
      Serial.printf("Steps: %d%%\n", pct);
      break;
    }

    default: break;
  }
  stepNo++;
}

// ---------- Commands ----------
void printHelp() {
  Serial.println();
  Serial.println("=========== LAMP TEST COMMANDS ===========");
  Serial.println(" off          all lamps off (stops pattern)");
  Serial.println(" on           all lamps 100% (stops pattern)");
  Serial.println(" 0-100        all lamps at that %, e.g. 50");
  Serial.println(" l1 50        one lamp at a %, e.g. l2 100, l3 0");
  Serial.println(" blink        all lamps flash together");
  Serial.println(" chase        one lamp at a time 1 > 2 > 3");
  Serial.println(" knight       back and forth 1 > 2 > 3 > 2 > 1");
  Serial.println(" fade         all lamps dim up and down");
  Serial.println(" steps        0 > 30 > 60 > 80 > 100 % (system levels)");
  Serial.println(" speed 500    pattern speed in ms (50-5000)");
  Serial.println(" status       show lamp levels");
  Serial.println(" help         show this list");
  Serial.println("==========================================");
}

void runCommand(String cmd) {
  cmd.trim();
  cmd.toLowerCase();
  if (cmd.length() == 0) return;

  if (cmd == "off")         { pattern = STATIC; setAll(0);   printLevels(); }
  else if (cmd == "on")     { pattern = STATIC; setAll(100); printLevels(); }
  else if (cmd == "blink")  startPattern(BLINK);
  else if (cmd == "chase")  startPattern(CHASE);
  else if (cmd == "knight") startPattern(KNIGHT);
  else if (cmd == "fade")   startPattern(FADE);
  else if (cmd == "steps")  startPattern(STEPS);
  else if (cmd == "status") printLevels();
  else if (cmd == "help")   printHelp();
  else if (cmd.startsWith("speed")) {
    long ms = cmd.substring(5).toInt();
    if (ms >= 50 && ms <= 5000) { speedMs = ms; Serial.printf(">> Speed: %lu ms\n", speedMs); }
    else Serial.println("Speed must be 50-5000, e.g. speed 500");
  }
  else if (cmd[0] == 'l' && cmd.length() >= 2) {          // l1 50 / lb 100
    int idx = (cmd[1] == 'b') ? 3 : cmd[1] - '1';
    int sp = cmd.indexOf(' ');
    if (idx < 0 || idx >= NUM_LAMPS || sp < 0) {
      Serial.println(LAMP_B_INSTALLED ? "Use l1, l2, l3 or lb, e.g. l2 50"
                                      : "Use l1, l2 or l3, e.g. l2 50");
    } else {
      int pct = cmd.substring(sp + 1).toInt();
      if (pct < 0 || pct > 100) { Serial.println("Value must be 0-100"); return; }
      pattern = STATIC;
      setLamp(idx, pct);
      printLevels();
    }
  }
  else if (isDigit(cmd[0])) {
    int pct = cmd.toInt();
    if (pct < 0 || pct > 100) { Serial.println("Value must be 0-100"); return; }
    pattern = STATIC;
    setAll(pct);
    printLevels();
  }
  else {
    Serial.printf("Unknown command \"%s\". Type help\n", cmd.c_str());
  }
}

void readSerial() {
  static String line;
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n' || c == '\r') { runCommand(line); line = ""; }
    else if (line.length() < 30) line += c;
  }
}

// ---------- Main ----------
void setup() {
  for (int i = 0; i < NUM_LAMPS; i++) setLamp(i, 0);   // start with everything off
  Serial.begin(115200);
  delay(500);
  Serial.println();
  Serial.println("Lamp test started");
  printHelp();
  startPattern(CHASE);
}

void loop() {
  readSerial();
  runPattern();
}
