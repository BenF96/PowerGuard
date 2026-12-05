// One-off provisioning tool: connect exactly ONE PZEM-004T V3.0 to the bus
// (TX/RX per kUartTxPin/kUartRxPin below), set kNewAddress, then flash this
// standalone project with the meter's power on:
//   cd tools/set_pzem_address && pio run -t upload && pio device monitor
// Repeat once per meter (addresses 1-4) before wiring them all onto the
// shared bus. Standalone project -- does not depend on the main firmware.
//
// Built on MycilaPZEM: begin() on the general address (0xF8) detects the
// single connected meter's current address, then setDeviceAddress() writes
// the new one and verifies it by reading the meter back at that address.
// The result is re-printed every few seconds so it can't be missed if the
// serial monitor is opened after boot.

#include <Arduino.h>
#include <MycilaPZEM.h>

constexpr int kUartNum = 2;
constexpr int kUartTxPin = 14;
constexpr int kUartRxPin = 27;

constexpr uint8_t kNewAddress = 1; // <-- change this before each run (1, then 2, then 3, then 4)

HardwareSerial uart(kUartNum);
Mycila::PZEM pzem;

char gResult[192] = "not run";

static void provision() {
    if (kNewAddress < MYCILA_PZEM_ADDRESS_MIN || kNewAddress > MYCILA_PZEM_ADDRESS_MAX) {
        snprintf(gResult, sizeof(gResult), "FAILED: address must be between %d and %d",
                 MYCILA_PZEM_ADDRESS_MIN, MYCILA_PZEM_ADDRESS_MAX);
        return;
    }

    // Library takes (rxPin, txPin) from the ESP32's point of view.
    pzem.begin(uart, kUartRxPin, kUartTxPin, MYCILA_PZEM_ADDRESS_GENERAL);
    if (!pzem.isEnabled()) {
        snprintf(gResult, sizeof(gResult), "FAILED: PZEM init failed - invalid pins?");
        return;
    }

    // begin() on the general address replaces it with the detected address;
    // if it is still 0xF8, no meter answered the address query.
    const uint8_t current = pzem.getDeviceAddress();
    if (current == MYCILA_PZEM_ADDRESS_GENERAL) {
        snprintf(gResult, sizeof(gResult),
                 "FAILED: no meter answered - check meter TX->GPIO%d, meter RX->GPIO%d, GND, "
                 "meter AC power, and that only ONE meter is connected.",
                 kUartRxPin, kUartTxPin);
        pzem.end();
        return;
    }
    Serial.printf("Meter currently at address 0x%02X\n", current);

    if (!pzem.setDeviceAddress(kNewAddress)) {
        snprintf(gResult, sizeof(gResult), "FAILED: meter at 0x%02X did not confirm new address %d.",
                 current, kNewAddress);
        pzem.end();
        return;
    }

    // read() goes to the new address, so success confirms it on the wire.
    if (pzem.read()) {
        snprintf(gResult, sizeof(gResult), "CONFIRMED: address set to %d (was 0x%02X).", kNewAddress, current);
    } else {
        snprintf(gResult, sizeof(gResult),
                 "UNVERIFIED: address %d written but the verification read failed - re-run.", kNewAddress);
    }
    pzem.end();
}

static bool gDone = false;
static uint32_t gAttempt = 0;

static void attempt() {
    gAttempt++;
    provision();
    gDone = strncmp(gResult, "CONFIRMED", 9) == 0;
    Serial.printf("[attempt %lu] %s\n", (unsigned long)gAttempt, gResult);
}

void setup() {
    Serial.begin(115200);
    delay(1000);
    Serial.printf("\n=== set_pzem_address: target address %d ===\n", kNewAddress);
    attempt();
}

// Keep retrying until the meter confirms the new address, so wiring/power
// fixes take effect without pressing EN. Once confirmed, just repeat the result.
void loop() {
    delay(3000);
    if (gDone) {
        Serial.println(gResult);
    } else {
        attempt();
    }
}
