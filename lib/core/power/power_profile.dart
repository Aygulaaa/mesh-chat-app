/// How aggressively the radios may use the battery.
///
/// | | foreground | background |
/// |---|---|---|
/// | BLE scan (Android) | low latency, every advertisement | low power (hardware duty cycle ≈ 10 %), each device reported once |
/// | Idle BLE connections (Android) | balanced interval | low-power interval |
/// | Busy connections (file transfer) | high priority | high priority |
/// | Periodic announce | every 45 s | every 3 min |
/// | CPU | awake (screen is on) | sleeps; short wake locks only while packets flow |
enum PowerProfile { foreground, background }

/// Implemented by transports that can adapt their radio usage.
abstract interface class PowerAwareTransport {
  void setPowerProfile(PowerProfile profile);
}
