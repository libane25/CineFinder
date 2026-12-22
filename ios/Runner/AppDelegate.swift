import AVFoundation
import AVKit
import Flutter
import GoogleCast
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var originalBrightness: CGFloat?
  private var castChannel: FlutterMethodChannel?
  private var pendingCast: [String: Any]?
  private var airPlayPlayer: AVPlayer?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Chromecast: Default Media Receiver, discovery starts on
    // Cast button tap (local-network prompt then, not at launch).
    let criteria = GCKDiscoveryCriteria(
      applicationID: kGCKDefaultMediaReceiverApplicationID)
    let options = GCKCastOptions(discoveryCriteria: criteria)
    options.physicalVolumeButtonsWillControlDeviceVolume = true
    GCKCastContext.setSharedInstanceWith(options)
    GCKCastContext.sharedInstance().sessionManager.add(self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CineFinderSystem") {
      let channel = FlutterMethodChannel(
        name: "cinefinder/system", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        switch call.method {
        case "setBrightness":
          let value = (call.arguments as? NSNumber)?.doubleValue ?? -1
          if value < 0 {
            if let original = self.originalBrightness {
              UIScreen.main.brightness = original
              self.originalBrightness = nil
            }
          } else {
            if self.originalBrightness == nil {
              self.originalBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = CGFloat(min(max(value, 0.02), 1.0))
          }
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CineFinderCast") {
      let channel = FlutterMethodChannel(
        name: "cinefinder/cast", binaryMessenger: registrar.messenger())
      castChannel = channel
      channel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else { result(nil); return }
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "load":
          self.pendingCast = args
          if let session = GCKCastContext.sharedInstance().sessionManager
            .currentCastSession, session.connectionState == .connected {
            self.loadCast(session: session, args: args)
          }
          result(true)
        case "stop":
          self.pendingCast = nil
          GCKCastContext.sharedInstance().sessionManager.currentCastSession?
            .remoteMediaClient?.stop()
          result(nil)
        case "showPicker":
          // Real SDK device picker (a detached GCKUICastButton
          // sendActions does nothing — it has no window).
          GCKCastContext.sharedInstance().presentCastDialog()
          result(true)
        case "airPlay":
          result(self.presentAirPlay(args: args))
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      registrar.register(
        CastButtonFactory(messenger: registrar.messenger()),
        withId: "cinefinder/cast_button")
      registrar.register(
        AirPlayButtonFactory(messenger: registrar.messenger()),
        withId: "cinefinder/airplay_button")
    }
  }

  private func loadCast(session: GCKCastSession, args: [String: Any]) {
    guard let urlString = args["url"] as? String,
      let url = URL(string: urlString),
      let client = session.remoteMediaClient
    else { return }
    let metadata = GCKMediaMetadata(metadataType: .movie)
    metadata.setString(args["title"] as? String ?? "CineFinder", forKey: kGCKMetadataKeyTitle)
    if let poster = args["poster"] as? String, let posterURL = URL(string: poster) {
      metadata.addImage(GCKImage(url: posterURL, width: 480, height: 720))
    }
    var tracks: [GCKMediaTrack] = []
    if let subs = args["subtitles"] as? [[String: Any]] {
      for (i, sub) in subs.enumerated() {
        guard let subURL = sub["url"] as? String,
          subURL.lowercased().contains(".vtt")
        else { continue }
        if let track = GCKMediaTrack(
          identifier: i + 1,
          contentIdentifier: subURL,
          contentType: "text/vtt",
          type: .text,
          textSubtype: .subtitles,
          name: sub["label"] as? String ?? "Subtitles",
          languageCode: sub["lang"] as? String ?? "en",
          customData: nil)
        {
          tracks.append(track)
        }
      }
    }
    let builder = GCKMediaInformationBuilder(contentURL: url)
    builder.streamType = .buffered
    builder.contentType = args["contentType"] as? String ?? "video/mp4"
    builder.metadata = metadata
    if !tracks.isEmpty { builder.mediaTracks = tracks }
    let loadOptions = GCKMediaLoadOptions()
    loadOptions.autoplay = true
    loadOptions.playPosition =
      TimeInterval((args["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
    if let first = tracks.first {
      loadOptions.activeTrackIDs = [NSNumber(value: first.identifier)]
    }
    client.loadMedia(builder.build(), with: loadOptions)
    castChannel?.invokeMethod("casting", arguments: session.device.friendlyName)
  }

  /// Real AirPlay video: native AVPlayer with external playback.
  /// User taps AirPlay icon in AVPlayer controls to pick Apple TV.
  /// HLS/MP4/MOV only — Dart warns for MKV before calling.
  private func presentAirPlay(args: [String: Any]) -> Bool {
    guard let urlString = args["url"] as? String,
      let url = URL(string: urlString)
    else { return false }
    let player = AVPlayer(url: url)
    player.allowsExternalPlayback = true
    player.usesExternalPlaybackWhileExternalScreenIsActive = true
    airPlayPlayer = player
    let position = TimeInterval(
      (args["positionMs"] as? NSNumber)?.doubleValue ?? 0) / 1000.0
    if position > 0 {
      player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
    }
    let vc = AVPlayerViewController()
    vc.player = player
    vc.allowsPictureInPicturePlayback = true
    guard let root = UIApplication.shared.connectedScenes
      .compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController })
      .first
    else { return false }
    var top = root
    while let presented = top.presentedViewController { top = presented }
    top.present(vc, animated: true) { player.play() }
    return true
  }
}

extension AppDelegate: GCKSessionManagerListener {
  func sessionManager(
    _ sessionManager: GCKSessionManager, didStart session: GCKCastSession
  ) {
    if let args = pendingCast { loadCast(session: session, args: args) }
  }
  func sessionManager(
    _ sessionManager: GCKSessionManager, didResumeCastSession session: GCKCastSession
  ) {
    if let args = pendingCast { loadCast(session: session, args: args) }
  }
  func sessionManager(
    _ sessionManager: GCKSessionManager, didEnd session: GCKCastSession,
    withError error: Error?
  ) {
    castChannel?.invokeMethod("castEnded", arguments: nil)
  }
}

class CastButtonFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    return CastButtonView(frame: frame)
  }
}

class CastButtonView: NSObject, FlutterPlatformView {
  private let button: GCKUICastButton
  init(frame: CGRect) {
    button = GCKUICastButton(frame: frame)
    button.tintColor = .white
    super.init()
  }
  func view() -> UIView { return button }
}

class AirPlayButtonFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func create(
    withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?
  ) -> FlutterPlatformView {
    return AirPlayButtonView(frame: frame)
  }
}

class AirPlayButtonView: NSObject, FlutterPlatformView {
  private let picker: AVRoutePickerView
  init(frame: CGRect) {
    picker = AVRoutePickerView(frame: frame)
    picker.tintColor = .white
    picker.activeTintColor = .systemPurple
    picker.prioritizesVideoDevices = true
    super.init()
  }
  func view() -> UIView { return picker }
}
