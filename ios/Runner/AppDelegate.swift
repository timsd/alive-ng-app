import UIKit
import Flutter
import UserNotifications
import AVFoundation
#if canImport(WidgetKit)
import WidgetKit
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  private static let widgetAppGroup = "group.com.alive.alivengiosapp"
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Request notification permissions
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
      let authOptions: UNAuthorizationOptions = [.alert, .badge, .sound]
      UNUserNotificationCenter.current().requestAuthorization(
        options: authOptions,
        completionHandler: {_, _ in })
    } else {
      let settings: UIUserNotificationSettings =
      UIUserNotificationSettings(types: [.alert, .badge, .sound], categories: nil)
      application.registerUserNotificationSettings(settings)
    }
    
    application.registerForRemoteNotifications()
    configureSharedAudioSession()
    
    // Setup method channels for native functionality & Daily Verse WidgetKit bridge
    if let controller = window?.rootViewController as? FlutterViewController {
      let nativeChannel = FlutterMethodChannel(
        name: "com.alive.alivengandroidapp/native",
        binaryMessenger: controller.binaryMessenger
      )
      nativeChannel.setMethodCallHandler({
        (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
        switch call.method {
        case "openUrl":
          if let args = call.arguments as? Dictionary<String, Any>,
             let urlString = args["url"] as? String,
             let url = URL(string: urlString) {
            if UIApplication.shared.canOpenURL(url) {
              UIApplication.shared.open(url, options: [:], completionHandler: nil)
              result(true)
            } else {
              result(FlutterError(code: "INVALID_URL", message: "Cannot open URL", details: nil))
            }
          } else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "URL is required", details: nil))
          }

        case "shareText":
          if let args = call.arguments as? Dictionary<String, Any>,
             let text = args["text"] as? String {
            let subject = args["subject"] as? String
            self.shareText(text: text, subject: subject, result: result)
          } else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Text is required", details: nil))
          }

        case "makePhoneCall":
          if let args = call.arguments as? Dictionary<String, Any>,
             let phoneNumber = args["phoneNumber"] as? String {
            self.makePhoneCall(phoneNumber: phoneNumber, result: result)
          } else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Phone number is required", details: nil))
          }

        case "sendEmail":
          if let args = call.arguments as? Dictionary<String, Any>,
             let email = args["email"] as? String {
            let subject = args["subject"] as? String
            let body = args["body"] as? String
            self.sendEmail(email: email, subject: subject, body: body, result: result)
          } else {
            result(FlutterError(code: "INVALID_ARGUMENT", message: "Email is required", details: nil))
          }

        case "configureAudioSession":
          self.configureSharedAudioSession()
          result(true)

        default:
          result(FlutterMethodNotImplemented)
        }
      })

      let widgetChannel = FlutterMethodChannel(
        name: "com.alive.alivengandroidapp/daily_verse_widget",
        binaryMessenger: controller.binaryMessenger
      )
      widgetChannel.setMethodCallHandler({
        (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
        switch call.method {
        case "updateWidgetData":
          if let args = call.arguments as? [String: Any],
             let defaults = UserDefaults(suiteName: AppDelegate.widgetAppGroup) {
            defaults.set(args["verse"] as? String ?? "", forKey: "verse")
            defaults.set(args["reference"] as? String ?? "", forKey: "reference")
            defaults.set(args["translation"] as? String ?? "KJV", forKey: "translation")
            defaults.set(args["streak"] as? Int ?? 0, forKey: "streak")
            defaults.set(args["points"] as? Int ?? 0, forKey: "points")
            defaults.set(args["dateKey"] as? String ?? "", forKey: "date_key")
            defaults.synchronize()
            #if canImport(WidgetKit)
            if #available(iOS 14.0, *) {
              WidgetCenter.shared.reloadAllTimelines()
            }
            #endif
            result(true)
          } else {
            result(false)
          }
        case "isPinSupported", "requestPinWidget":
          // iOS widgets are added via Home Screen long-press -> "+" -> ALIVE Nigeria
          result(false)
        default:
          result(FlutterMethodNotImplemented)
        }
      })
    }
    
    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
  
  private func shareText(text: String, subject: String?, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      let activityViewController = UIActivityViewController(activityItems: [text], applicationActivities: nil)
      
      if let subject = subject {
        activityViewController.setValue(subject, forKey: "subject")
      }
      
      if let rootViewController = UIApplication.shared.windows.first?.rootViewController {
        // For iPad
        if let popover = activityViewController.popoverPresentationController {
          popover.sourceView = rootViewController.view
          popover.sourceRect = CGRect(x: rootViewController.view.bounds.midX,
                                    y: rootViewController.view.bounds.midY,
                                    width: 0, height: 0)
          popover.permittedArrowDirections = []
        }
        
        rootViewController.present(activityViewController, animated: true) {
          result(true)
        }
      } else {
        result(FlutterError(code: "NO_CONTROLLER", message: "No view controller available", details: nil))
      }
    }
  }
  
  private func makePhoneCall(phoneNumber: String, result: @escaping FlutterResult) {
    if let url = URL(string: "tel://\(phoneNumber)") {
      if UIApplication.shared.canOpenURL(url) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        result(true)
      } else {
        result(FlutterError(code: "CANNOT_CALL", message: "Cannot make phone calls on this device", details: nil))
      }
    } else {
      result(FlutterError(code: "INVALID_NUMBER", message: "Invalid phone number", details: nil))
    }
  }
  
  private func sendEmail(email: String, subject: String?, body: String?, result: @escaping FlutterResult) {
    var urlString = "mailto:\(email)"
    var queryItems: [String] = []
    
    if let subject = subject {
      queryItems.append("subject=\(subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
    }
    
    if let body = body {
      queryItems.append("body=\(body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
    }
    
    if !queryItems.isEmpty {
      urlString += "?" + queryItems.joined(separator: "&")
    }
    
    if let url = URL(string: urlString) {
      if UIApplication.shared.canOpenURL(url) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
        result(true)
      } else {
        result(FlutterError(code: "NO_EMAIL_APP", message: "No email app available", details: nil))
      }
    } else {
      result(FlutterError(code: "INVALID_EMAIL", message: "Invalid email address", details: nil))
    }
  }

  /// Ensures AVAudioSession uses .playAndRecord with .mixWithOthers and
  /// .defaultToSpeaker so WebRTC and SFSpeechRecognizer share the mic cleanly
  /// without audio-focus contention.
  private func configureSharedAudioSession() {
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(
        .playAndRecord,
        mode: .voiceChat,
        options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
      )
      try session.setActive(true)
    } catch {
      NSLog("[AppDelegate] AVAudioSession configuration warning: \(error.localizedDescription)")
    }
  }
}