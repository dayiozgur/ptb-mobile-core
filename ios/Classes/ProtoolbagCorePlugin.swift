import Flutter
import UIKit
import Network
import Security
import CommonCrypto

/// Native half of protoolbag_core. Channel `protoolbag_core/security`:
///  - `chainSpkiSha256(host, port, timeoutMs)` -> [String]: base64 SHA-256 of the
///    SubjectPublicKeyInfo of every certificate of the evaluated trust chain (leaf first).
///    The TLS handshake is evaluated against the system trust store with host-name checking
///    before the chain is reported, so an untrusted chain never gets compared.
///  - `rootChecks()` -> [String]: names of the (heuristic) jailbreak checks that fired.
///    Advisory only; the app never blocks on it.
///  - `deviceSummary()` -> {model, kind, osVersion}: device registry description (no hardware ids).
/// Nothing here logs hosts, hashes or paths.
public class ProtoolbagCorePlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "protoolbag_core/security",
                                       binaryMessenger: registrar.messenger())
    let instance = ProtoolbagCorePlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "chainSpkiSha256":
      guard let args = call.arguments as? [String: Any], let host = args["host"] as? String,
            !host.isEmpty else {
        result(FlutterError(code: "BAD_ARGS", message: "host missing", details: nil))
        return
      }
      let port = (args["port"] as? Int) ?? 443
      let timeoutMs = (args["timeoutMs"] as? Int) ?? 8000
      ChainProbe.run(host: host, port: port, timeoutMs: timeoutMs) { hashes in
        DispatchQueue.main.async {
          if let hashes = hashes {
            result(hashes)
          } else {
            result(FlutterError(code: "PROBE_FAILED", message: "probe failed", details: nil))
          }
        }
      }
    case "rootChecks":
      result(JailbreakHeuristics.firedChecks())
    case "blurOn":
      AppSwitcherBlur.install()
      result(true)
    case "secureOn", "secureOff":
      result(true) // Android-only (FLAG_SECURE); iOS relies on the app-switcher blur
    case "deviceSummary":
      // Device registry (account-devices): model identifier (e.g. "iPhone15,4", mapped to a
      // marketing family in Dart), device kind and OS version. No identifierForVendor, no
      // advertising id, no serial.
      result([
        "model": DeviceSummary.modelIdentifier(),
        "kind": UIDevice.current.model,
        "osVersion": UIDevice.current.systemVersion,
      ])
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

/// Hardware model identifier ("iPhone15,4"); the simulator reports the simulated model.
private enum DeviceSummary {
  static func modelIdentifier() -> String {
    if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
       !simulated.isEmpty {
      return simulated
    }
    var sysinfo = utsname()
    uname(&sysinfo)
    return Mirror(reflecting: sysinfo.machine).children.reduce("") { acc, element in
      guard let value = element.value as? Int8, value != 0 else { return acc }
      return acc + String(UnicodeScalar(UInt8(value)))
    }
  }
}

/// One TLS handshake (no HTTP request) through Network.framework, reading the evaluated chain.
private final class ChainProbe {
  private static let queue = DispatchQueue(label: "protoolbag_core.chain_probe")

  static func run(host: String, port: Int, timeoutMs: Int, completion: @escaping ([String]?) -> Void) {
    var finished = false
    let lock = NSLock()
    func finish(_ value: [String]?, _ connection: NWConnection?) {
      lock.lock()
      defer { lock.unlock() }
      if finished { return }
      finished = true
      connection?.cancel()
      completion(value)
    }

    guard let nwPort = NWEndpoint.Port(rawValue: UInt16(truncatingIfNeeded: port)) else {
      completion(nil)
      return
    }
    let tlsOptions = NWProtocolTLS.Options()
    var chainHashes: [String]? = nil
    sec_protocol_options_set_tls_server_name(tlsOptions.securityProtocolOptions, host)
    sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, secTrust, complete in
      let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
      SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString))
      var error: CFError?
      let trusted = SecTrustEvaluateWithError(trust, &error)
      if trusted {
        var certs: [SecCertificate] = []
        if #available(iOS 15.0, *) {
          certs = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        } else {
          for i in 0..<SecTrustGetCertificateCount(trust) {
            if let c = SecTrustGetCertificateAtIndex(trust, i) { certs.append(c) }
          }
        }
        chainHashes = certs.compactMap { SpkiHasher.base64Sha256(of: $0) }
      }
      complete(trusted)
    }, queue)

    let params = NWParameters(tls: tlsOptions)
    let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
    connection.stateUpdateHandler = { state in
      switch state {
      case .ready:
        finish(chainHashes, connection)
      case .failed, .cancelled:
        finish(nil, connection)
      default:
        break
      }
    }
    connection.start(queue: queue)
    queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
      finish(nil, connection)
    }
  }
}

/// SPKI DER = fixed ASN.1 header for the key type + the raw public key bytes.
private enum SpkiHasher {
  private static let rsa2048: [UInt8] = [0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
                                         0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00]
  private static let rsa3072: [UInt8] = [0x30, 0x82, 0x01, 0xa2, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
                                         0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x8f, 0x00]
  private static let rsa4096: [UInt8] = [0x30, 0x82, 0x02, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
                                         0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x02, 0x0f, 0x00]
  private static let ecP256: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02,
                                        0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03,
                                        0x42, 0x00]
  private static let ecP384: [UInt8] = [0x30, 0x76, 0x30, 0x10, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02,
                                        0x01, 0x06, 0x05, 0x2b, 0x81, 0x04, 0x00, 0x22, 0x03, 0x62, 0x00]

  static func base64Sha256(of cert: SecCertificate) -> String? {
    guard let key = SecCertificateCopyKey(cert),
          let attrs = SecKeyCopyAttributes(key) as? [CFString: Any],
          let type = attrs[kSecAttrKeyType] as? String,
          let bits = attrs[kSecAttrKeySizeInBits] as? Int,
          let raw = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
    let header: [UInt8]?
    if type == (kSecAttrKeyTypeRSA as String) {
      switch bits {
      case 2048: header = rsa2048
      case 3072: header = rsa3072
      case 4096: header = rsa4096
      default: header = nil
      }
    } else if type == (kSecAttrKeyTypeECSECPrimeRandom as String) {
      switch bits {
      case 256: header = ecP256
      case 384: header = ecP384
      default: header = nil
      }
    } else {
      header = nil
    }
    guard let h = header else { return nil }
    var data = Data(h)
    data.append(raw)
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
    return Data(digest).base64EncodedString()
  }
}

/// Covers the key window with a blur while the app is inactive, so the app-switcher snapshot
/// (and control-centre / incoming-call overlays) never show content. Installed once.
private enum AppSwitcherBlur {
  private static var installed = false
  private static let tag = 0x50544231 // "PTB1"

  static func install() {
    if installed { return }
    installed = true
    let nc = NotificationCenter.default
    nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
      guard let window = keyWindow(), window.viewWithTag(tag) == nil else { return }
      let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
      blur.frame = window.bounds
      blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      blur.tag = tag
      window.addSubview(blur)
    }
    nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
      keyWindow()?.viewWithTag(tag)?.removeFromSuperview()
    }
  }

  private static func keyWindow() -> UIWindow? {
    return UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
  }
}

private enum JailbreakHeuristics {
  static func firedChecks() -> [String] {
    #if targetEnvironment(simulator)
    return []
    #else
    var fired: [String] = []
    let paths = [
      "/Applications/Cydia.app", "/Applications/Sileo.app", "/Applications/Zebra.app",
      "/Library/MobileSubstrate/MobileSubstrate.dylib", "/bin/bash", "/usr/sbin/sshd",
      "/etc/apt", "/private/var/lib/apt/", "/usr/bin/ssh", "/var/jb",
    ]
    let fm = FileManager.default
    if paths.contains(where: { fm.fileExists(atPath: $0) }) { fired.append("jailbreak_files") }
    let probe = "/private/ptb_sandbox_probe.txt"
    do {
      try "x".write(toFile: probe, atomically: true, encoding: .utf8)
      try? fm.removeItem(atPath: probe)
      fired.append("sandbox_write")
    } catch {
      // Expected on a stock device.
    }
    return fired
    #endif
  }
}
