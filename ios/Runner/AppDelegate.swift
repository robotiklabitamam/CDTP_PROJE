import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let announcer = SpeechAnnouncer()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "cdtp/speech",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [announcer] call, result in
      switch call.method {
      case "speak":
        announcer.speak(call.arguments as? String ?? "")
        result(nil)
      case "stop":
        announcer.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    announcer.prepare()
  }
}

/// Sesli bildirim (lib/audio/voice_announcer.dart). Bütün işler kendi seri
/// kuyruğunda yapılır: ana iş parçacığını (BLE, arayüz) bekletmez.
final class SpeechAnnouncer {
  private let queue = DispatchQueue(label: "cdtp.speech", qos: .userInitiated)
  private let synthesizer = AVSpeechSynthesizer()
  private lazy var voice = AVSpeechSynthesisVoice(language: "tr-TR")

  /// Ses oturumunu ve Türkçe sesi açılışta hazırlar; kategori video kaydı
  /// sürerken değişmesin.
  func prepare() {
    queue.async {
      self.configureSession()
      _ = self.voice
    }
  }

  func speak(_ text: String) {
    guard !text.isEmpty else { return }
    queue.async {
      self.configureSession()
      do {
        try AVAudioSession.sharedInstance().setActive(true)
      } catch {
        NSLog("Sesli bildirim: ses oturumu acilamadi: \(error)")
      }
      // Süren cümle kesilir, yenisi okunur: kuyruk birikmez.
      if self.synthesizer.isSpeaking {
        self.synthesizer.stopSpeaking(at: .immediate)
      }
      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = self.voice
      self.synthesizer.speak(utterance)
    }
  }

  func stop() {
    queue.async { _ = self.synthesizer.stopSpeaking(at: .immediate) }
  }

  /// .playback: sessiz anahtarı açıkken de duyulur. .mixWithOthers: başka sesi
  /// kesmez. Kamera sesi kullanmadığı için (enableAudio: false) kayıtla çakışmaz.
  private func configureSession() {
    let session = AVAudioSession.sharedInstance()
    if session.category == .playback && session.categoryOptions.contains(.mixWithOthers) { return }
    do {
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
    } catch {
      NSLog("Sesli bildirim: ses kategorisi ayarlanamadi: \(error)")
    }
  }
}
