#include "ble_link.h"

#include <NimBLEDevice.h>

namespace ble_link {
namespace {

NimBLEServer* gServer = nullptr;
NimBLECharacteristic* gTelemetry = nullptr;
NimBLECharacteristic* gCommand = nullptr;
NimBLECharacteristic* gCmdEvent = nullptr;

void (*gCommandCb)(uint8_t) = nullptr;

// BLE görevi → ana döngü komut kuyruğu.
QueueHandle_t gCmdQueue = nullptr;

// BLE görevinde yazılır, loop() içinde okunur.
volatile bool gConnected = false;
volatile bool gDisconnectedEvent = false;

// Telemetri alanları (ana döngü bağlamı).
uint8_t gSeq = 0;
uint8_t gBatteryPct = 0;
uint8_t gFlags = 0;
int16_t gTiltCdeg = 0;
uint16_t gBatteryMv = 0;
uint32_t gLastTelemetryMs = 0;

uint8_t gCmdSeq = 0;
// Telefondan gelmiş son komut hareket mi (kopmada DUR için).
bool gPhoneMoving = false;

// Yeniden başlatma zamanı (0 = yok). CMD_EVENT bildirimi gitsin diye gecikmeli.
uint32_t gRestartAt = 0;
constexpr uint32_t kRestartDelayMs = 300;

constexpr uint32_t kTelemetryPeriodMs = 1000;

inline void putU16(uint8_t* p, uint16_t v) {
  p[0] = v & 0xFF;
  p[1] = v >> 8;
}

inline void putU32(uint8_t* p, uint32_t v) {
  p[0] = v & 0xFF;
  p[1] = (v >> 8) & 0xFF;
  p[2] = (v >> 16) & 0xFF;
  p[3] = (v >> 24) & 0xFF;
}

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* server, NimBLEConnInfo& info) override {
    gConnected = true;
    // Bağlantı aralığı 30–60 ms, supervision timeout 2 s (10 ms birim).
    // [ŞARTNAME] kopma 2 s içinde fark edilmeli (uygulama.md 3.4).
    server->updateConnParams(info.getConnHandle(), 24, 48, 0, 200);
  }

  void onDisconnect(NimBLEServer* server, NimBLEConnInfo& info, int reason) override {
    gConnected = false;
    gDisconnectedEvent = true;
    NimBLEDevice::startAdvertising();
  }
};

class CommandCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* c, NimBLEConnInfo& info) override {
    NimBLEAttValue v = c->getValue();
    if (v.length() < 1 || gCmdQueue == nullptr) return;
    uint8_t cmd = v.data()[0];
    xQueueSend(gCmdQueue, &cmd, 0);  // kısa tut: yalnızca kuyruğa at
  }
};

ServerCallbacks gServerCallbacks;
CommandCallbacks gCommandCallbacks;

void buildTelemetry(uint8_t* p) {
  p[0] = kProtocolVersion;
  p[1] = gSeq;
  p[2] = gBatteryPct;
  p[3] = gFlags;
  putU16(p + 4, static_cast<uint16_t>(gTiltCdeg));
  putU16(p + 6, gBatteryMv);
  putU32(p + 8, millis());
}

void sendTelemetry() {
  uint8_t p[12];
  gSeq++;
  buildTelemetry(p);
  gTelemetry->setValue(p, sizeof(p));
  if (gConnected) gTelemetry->notify();
}

}  // namespace

void begin(const char* name) {
  gCmdQueue = xQueueCreate(8, sizeof(uint8_t));

  NimBLEDevice::init(name);
  NimBLEDevice::setPower(9);  // dBm

  gServer = NimBLEDevice::createServer();
  gServer->setCallbacks(&gServerCallbacks, false);

  NimBLEService* svc = gServer->createService(kServiceUuid);
  gTelemetry = svc->createCharacteristic(kTelemetryUuid, NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY);
  gCommand = svc->createCharacteristic(kCommandUuid, NIMBLE_PROPERTY::WRITE);
  gCmdEvent = svc->createCharacteristic(kCmdEventUuid, NIMBLE_PROPERTY::NOTIFY);
  gCommand->setCallbacks(&gCommandCallbacks);

  uint8_t p[12];
  buildTelemetry(p);
  gTelemetry->setValue(p, sizeof(p));
  svc->start();

  // 128 bit UUID + bayraklar reklam paketine (21 bayt), ad scan response'a gider.
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->setName(name);
  adv->addServiceUUID(kServiceUuid);
  adv->enableScanResponse(true);
  adv->start();
}

void setTelemetry(uint8_t batteryPct, bool charging, int16_t tiltCdeg,
                  uint16_t batteryMv, bool motorsEnabled, bool fault) {
  gBatteryPct = batteryPct > 100 ? 100 : batteryPct;
  gFlags = (charging ? 0x01 : 0) | (motorsEnabled ? 0x02 : 0) | (fault ? 0x04 : 0);
  gTiltCdeg = tiltCdeg;
  gBatteryMv = batteryMv;
}

void onCommand(void (*cb)(uint8_t cmd)) { gCommandCb = cb; }

void notifyCommandEvent(uint8_t cmd, uint8_t source, uint8_t status, uint16_t gloveLatencyMs) {
  if (source == SRC_PHONE && status == ST_APPLIED) {
    if (isMotionCommand(cmd)) {
      gPhoneMoving = true;
    } else if (cmd == CMD_STOP || cmd == CMD_POWER_OFF) {
      gPhoneMoving = false;
    }
  } else if (source == SRC_GLOVE && status == ST_APPLIED) {
    gPhoneMoving = false;  // eldiven komutu telefonunkini geçersiz kıldı
  }
  if (gCmdEvent == nullptr) return;
  uint8_t p[10];
  p[0] = ++gCmdSeq;
  p[1] = cmd;
  p[2] = source;
  p[3] = status;
  putU16(p + 4, source == SRC_PHONE ? kLatencyUnknown : gloveLatencyMs);
  putU32(p + 6, millis());
  gCmdEvent->setValue(p, sizeof(p));
  if (gConnected) gCmdEvent->notify();
}

bool isConnected() { return gConnected; }

void loop() {
  if (gServer == nullptr) return;

  // Telefondan gelen komutlar (ana döngü bağlamında işlenir).
  uint8_t cmd;
  while (xQueueReceive(gCmdQueue, &cmd, 0) == pdTRUE) {
    if (!isValidCommand(cmd)) {
      notifyCommandEvent(cmd, SRC_PHONE, ST_INVALID);
    } else if (cmd == CMD_RESTART) {
      if (gCommandCb != nullptr) gCommandCb(CMD_STOP);  // önce dur
      notifyCommandEvent(CMD_RESTART, SRC_PHONE, ST_APPLIED);
      gRestartAt = millis() + kRestartDelayMs;
      if (gRestartAt == 0) gRestartAt = 1;
    } else if (gCommandCb != nullptr) {
      gCommandCb(cmd);
    }
  }

  if (gRestartAt != 0 && static_cast<int32_t>(millis() - gRestartAt) >= 0) {
    ESP.restart();
  }

  // Güvenlik: bağlantı koptuysa telefondan gelmiş hareket komutunu iptal et.
  if (gDisconnectedEvent) {
    gDisconnectedEvent = false;
    if (gPhoneMoving) {
      gPhoneMoving = false;
      if (gCommandCb != nullptr) gCommandCb(CMD_STOP);
    }
  }

  uint32_t now = millis();
  if (now - gLastTelemetryMs >= kTelemetryPeriodMs) {
    gLastTelemetryMs = now;
    sendTelemetry();
  }
}

}  // namespace ble_link
