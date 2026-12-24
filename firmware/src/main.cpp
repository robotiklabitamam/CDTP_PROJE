// ÇDTP robot — ble_link demo (uygulama.md 9.2).
//
// Robot olmadan uygulamayı denemek içindir: şarj ve eğim dummy değerlerdir.
// TODO(robot): Gerçek batarya ölçümü, IMU eğimi ve motor sürme Kontrol
// ekibinin firmware'inde; bu dosya yerine o firmware ble_link'i kullanacak.
//
// Seri port (115200 baud) komutları:
//   c          şarj bitini değiştir
//   g0 … g4    eldivenden komut gelmiş gibi davran (rastgele 50–300 ms gecikme)
//   e          eldiven bağlı/değil (bağlıyken telefonun hareket komutları reddedilir)
//   t<sayı>    eğimi sabitle (×100), örn. t1500 = 15°; "t" tek başına serbest bırakır
#include <Arduino.h>

#include "ble_link.h"

#ifndef LED_BUILTIN
#define LED_BUILTIN 2
#endif

namespace {

const char* const kCmdNames[] = {"DUR", "ILERI", "GERI", "SOLA DON", "SAGA DON"};

float gBattery = 100.0f;
bool gCharging = false;
bool gMotorsEnabled = false;  // gerçek robot gibi kapalı açılır; telefondan AÇ beklenir
bool gGloveActive = false;
int16_t gTilt = 0;  // telemetriye yazılan son eğim (×100)

constexpr int16_t kPowerOnMaxTilt = 2000;  // AÇ yalnız |eğim| < 20° iken kabul edilir

// Tek komut = tek ölçülü hareket: telefon 1 m, eldiven 0,5 m, dönüş 90°.
// Demo yalnız süreyi sayar ve bitince seri porta yazar.
uint8_t gMotion = 0;
uint32_t gMotionEnd = 0;
bool gTiltForced = false;
int16_t gForcedTilt = 0;

uint32_t gLastBatteryMs = 0;
uint32_t gLastTelemetryMs = 0;
uint32_t gLedOffAt = 0;

char gLine[24];
uint8_t gLineLen = 0;

void blink() {
  digitalWrite(LED_BUILTIN, HIGH);
  gLedOffAt = millis() + 120;
}

const char* cmdName(uint8_t cmd) {
  if (cmd <= ble_link::CMD_RIGHT) return kCmdNames[cmd];
  if (cmd == ble_link::CMD_POWER_OFF) return "KAPAT";
  if (cmd == ble_link::CMD_POWER_ON) return "AC";
  if (cmd == ble_link::CMD_RESTART) return "YENIDEN BASLAT";
  return "?";
}

void startMotion(uint8_t cmd, bool glove) {
  const bool turn = cmd == ble_link::CMD_LEFT || cmd == ble_link::CMD_RIGHT;
  gMotion = cmd;
  gMotionEnd = millis() + (turn ? 3500 : glove ? 3000 : 5500);
  Serial.printf("[hareket] %s %s\n", cmdName(cmd), turn ? "90 derece" : glove ? "0.5 m" : "1 m");
}

// Telefondan gelen komut (ble_link::loop() içinden, ana döngü bağlamında).
void onPhoneCommand(uint8_t cmd) {
  // TODO(robot): motor/denge firmware'ine burada iletilecek. KAPAT'ta
  // motor sürücüleri devre dışı bırakılıp denge döngüsü durdurulmalı.
  uint8_t status = ble_link::ST_APPLIED;
  if (cmd == ble_link::CMD_POWER_OFF) {
    gMotorsEnabled = false;
    gMotion = 0;
  } else if (cmd == ble_link::CMD_POWER_ON) {
    if (abs(gTilt) < kPowerOnMaxTilt) {
      gMotorsEnabled = true;
    } else {
      status = ble_link::ST_REJECTED;  // robot yatık
    }
  } else if (ble_link::isMotionCommand(cmd)) {
    if (!gMotorsEnabled || gGloveActive || cmd == gMotion) {
      status = ble_link::ST_REJECTED;  // kapalı, kumanda eldivende ya da aynı hareket sürüyor
    } else {
      startMotion(cmd, false);
    }
  } else if (cmd == ble_link::CMD_STOP) {
    gMotion = 0;
  }
  Serial.printf("[telefon] komut 0x%02x (%s)%s\n", cmd, cmdName(cmd),
                status == ble_link::ST_REJECTED ? " reddedildi (kapali, yatik, eldiven bagli ya da hareket suruyor)" : "");
  blink();
  ble_link::notifyCommandEvent(cmd, ble_link::SRC_PHONE, status);
}

void handleLine(const char* s) {
  if (s[0] == 'c' && s[1] == '\0') {
    gCharging = !gCharging;
    Serial.printf("sarj: %s\n", gCharging ? "evet" : "hayir");
  } else if (s[0] == 'e' && s[1] == '\0') {
    gGloveActive = !gGloveActive;
    Serial.printf("eldiven: %s\n", gGloveActive ? "bagli" : "bagli degil");
  } else if (s[0] == 'g' && s[1] >= '0' && s[1] <= '4' && s[2] == '\0') {
    uint8_t cmd = s[1] - '0';
    uint16_t latency = random(50, 301);
    Serial.printf("[eldiven] komut %u (%s), gecikme %u ms\n", cmd, cmdName(cmd), latency);
    blink();
    // Eldivende DUR (el düzeldi) süren hareketi kesmez; robot mesafeyi tamamlar.
    const bool motion = ble_link::isMotionCommand(cmd);
    const bool ok = !motion || gMotorsEnabled;
    if (motion && ok) startMotion(cmd, true);
    ble_link::notifyCommandEvent(cmd, ble_link::SRC_GLOVE,
                                 ok ? ble_link::ST_APPLIED : ble_link::ST_REJECTED, latency);
  } else if (s[0] == 't') {
    if (s[1] == '\0') {
      gTiltForced = false;
      Serial.println("egim: serbest");
    } else {
      gTiltForced = true;
      gForcedTilt = static_cast<int16_t>(constrain(atol(s + 1), -32768L, 32767L));
      Serial.printf("egim: %.2f derece\n", gForcedTilt / 100.0f);
    }
  } else if (s[0] != '\0') {
    Serial.println("komutlar: c | e | g0..g4 | t<x100> | t");
  }
}

void pollSerial() {
  while (Serial.available() > 0) {
    char ch = static_cast<char>(Serial.read());
    if (ch == '\r') continue;
    if (ch == '\n') {
      gLine[gLineLen] = '\0';
      handleLine(gLine);
      gLineLen = 0;
    } else if (gLineLen < sizeof(gLine) - 1) {
      gLine[gLineLen++] = ch;
    }
  }
}

int16_t dummyTilt(uint32_t now) {
  if (gTiltForced) return gForcedTilt;
  float t = now / 1000.0f;
  float deg = 3.0f * sinf(t / 4.0f) + (random(-30, 31) / 100.0f);
  return static_cast<int16_t>(deg * 100.0f);
}

}  // namespace

void setup() {
  Serial.begin(115200);
  pinMode(LED_BUILTIN, OUTPUT);
  randomSeed(esp_random());

  ble_link::begin("CDTP-ROBOT");
  ble_link::onCommand(onPhoneCommand);
  Serial.println("CDTP-ROBOT hazir, advertise ediliyor. Komutlar: c | e | g0..g4 | t<x100>");
}

void loop() {
  uint32_t now = millis();

  // Dummy batarya: her 10 s'de %1 azalır, şarjdayken artar.
  if (now - gLastBatteryMs >= 10000) {
    gLastBatteryMs = now;
    gBattery = constrain(gBattery + (gCharging ? 1.0f : -1.0f), 0.0f, 100.0f);
  }

  // Telemetri değerlerini güncelle (gönderimi ble_link 1 Hz'de yapar).
  if (now - gLastTelemetryMs >= 200) {
    gLastTelemetryMs = now;
    uint8_t pct = static_cast<uint8_t>(gBattery);
    uint16_t mv = 6400 + pct * 18;  // 2S Li-ion kabaca
    gTilt = dummyTilt(now);
    ble_link::setTelemetry(pct, gCharging, gTilt, mv, gMotorsEnabled, false);
  }

  if (gMotion != 0 && static_cast<int32_t>(now - gMotionEnd) >= 0) {
    Serial.printf("[hareket] %s bitti\n", cmdName(gMotion));
    gMotion = 0;
  }

  if (gLedOffAt != 0 && static_cast<int32_t>(now - gLedOffAt) >= 0) {
    gLedOffAt = 0;
    digitalWrite(LED_BUILTIN, LOW);
  }

  pollSerial();
  ble_link::loop();
}
