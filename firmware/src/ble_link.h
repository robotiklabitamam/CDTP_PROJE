// ÇDTP robot — BLE haberleşme modülü (uygulama.md bölüm 3 ve 9).
//
// ESP32 peripheral (GATT server), telefon central'dır. Protokolde yapılan her
// değişiklik aynı commit'te uygulama.md 3. bölüme ve lib/protocol/ altına da
// yansıtılmalıdır.
//
// Kullanım (ana robot firmware'i):
//   setup():  ble_link::begin();  ble_link::onCommand(komutUygula);
//   loop():   ble_link::setTelemetry(...);  ble_link::loop();
//   Bir komut işleme alındığında (telefon ya da eldiven):
//             ble_link::notifyCommandEvent(cmd, source, status, gecikme);
#pragma once

#include <Arduino.h>

namespace ble_link {

// --- GATT UUID'leri (uygulama.md 3) ---
constexpr const char* kServiceUuid   = "4570ee76-5ea5-486a-ad35-cd09392491e3";
constexpr const char* kTelemetryUuid = "dabc6282-5172-4642-8892-62566ad0398d";
constexpr const char* kCommandUuid   = "10ec17bd-3022-4505-b2fc-cd96074c5ab2";
constexpr const char* kCmdEventUuid  = "e63e1144-590d-4fda-af13-7deeb964aeef";

constexpr uint8_t kProtocolVersion = 1;

// --- Komut kodları (3.2). Eldiven de aynı kodları kullanır. ---
enum Command : uint8_t {
  CMD_STOP     = 0x00,
  CMD_FORWARD  = 0x01,
  CMD_BACKWARD = 0x02,
  CMD_LEFT     = 0x03,
  CMD_RIGHT    = 0x04,
  // Güç komutları (yalnızca telefondan).
  CMD_POWER_OFF = 0x10,  // motorlar + denge kapalı, ESP32/BLE açık kalır
  CMD_POWER_ON  = 0x11,  // motorlar + denge açık
  CMD_RESTART   = 0x12,  // ESP32'yi yeniden başlatır (modül kendisi yapar)
};

enum Source : uint8_t { SRC_PHONE = 0, SRC_GLOVE = 1 };

enum Status : uint8_t { ST_APPLIED = 0, ST_INVALID = 1, ST_REJECTED = 2 };

constexpr uint16_t kLatencyUnknown = 0xFFFF;

inline bool isMotionCommand(uint8_t cmd) { return cmd >= CMD_FORWARD && cmd <= CMD_RIGHT; }
inline bool isValidCommand(uint8_t cmd) {
  return cmd <= CMD_RIGHT || cmd == CMD_POWER_OFF || cmd == CMD_POWER_ON || cmd == CMD_RESTART;
}

// BLE'yi başlatır ve advertise etmeye başlar.
void begin(const char* name = "CDTP-ROBOT");

// Son telemetri değerlerini günceller. Modül bunları 1 Hz'de kendisi gönderir.
void setTelemetry(uint8_t batteryPct, bool charging, int16_t tiltCdeg,
                  uint16_t batteryMv, bool motorsEnabled, bool fault);

// Telefondan geçerli bir komut gelince çağrılacak fonksiyon.
// CMD_POWER_OFF/ON da buraya gelir: robot motorları ve dengeyi kapatıp açar,
// kapalıyken hareket komutlarını ST_REJECTED ile bildirir ve telemetride
// motorsEnabled'ı doğru gönderir.
// CMD_RESTART buraya CMD_STOP olarak gelir (önce dur); ardından modül
// CMD_EVENT gönderir ve ~300 ms sonra ESP.restart() çağırır.
// Not: BLE görevinde değil, ble_link::loop() içinden (ana döngü bağlamında)
// çağrılır; motor koduna doğrudan erişmek güvenlidir.
// Geçersiz kodlar burada çağrılmaz; modül CMD_EVENT(status=invalid) gönderir.
// BLE bağlantısı koparsa ve telefondan gelen son komut hareketse, modül
// güvenlik için bu fonksiyonu CMD_STOP ile çağırır (uygulama.md 3.4).
void onCommand(void (*cb)(uint8_t cmd));

// Robot bir komutu işleme aldığında çağrılır (kaynak telefon ya da eldiven).
// Bağlı telefon varsa CMD_EVENT bildirimi hemen gönderilir.
void notifyCommandEvent(uint8_t cmd, uint8_t source, uint8_t status,
                        uint16_t gloveLatencyMs = kLatencyUnknown);

bool isConnected();

// Ana döngüden sık çağrılmalı; bloklamaz. 1 Hz telemetri ve komut kuyruğu.
void loop();

}  // namespace ble_link
