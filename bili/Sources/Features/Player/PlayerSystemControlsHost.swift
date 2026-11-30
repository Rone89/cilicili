import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import UIKit

@MainActor
final class PlayerSystemControlsController: ObservableObject {
    private weak var volumeView: MPVolumeView?
    private weak var screen: UIScreen?
    private var outputVolumeCancellable: AnyCancellable?

    @Published private(set) var outputVolume: Float

    init() {
        let audioSession = AVAudioSession.sharedInstance()
        outputVolume = audioSession.outputVolume
        outputVolumeCancellable = audioSession.publisher(for: \.outputVolume, options: [.new])
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.outputVolume = value
            }
    }

    var displayBrightness: Float? {
        screen.map { Float($0.brightness) }
    }

    func attach(volumeView: MPVolumeView, screen: UIScreen?) {
        self.volumeView = volumeView
        self.screen = screen
    }

    func setOutputVolume(_ value: Float) {
        guard let volumeView, let slider = Self.findVolumeSlider(in: volumeView) else { return }
        slider.setValue(min(max(value, 0), 1), animated: false)
        slider.sendActions(for: .valueChanged)
    }

    private static func findVolumeSlider(in view: UIView) -> UISlider? {
        if let slider = view as? UISlider {
            return slider
        }
        for subview in view.subviews {
            if let slider = findVolumeSlider(in: subview) {
                return slider
            }
        }
        return nil
    }

    func setDisplayBrightness(_ value: Float) {
        screen?.brightness = CGFloat(min(max(value, 0), 1))
    }
}

struct PlayerSystemControlsHost: UIViewRepresentable {
    let controller: PlayerSystemControlsController

    func makeUIView(context _: Context) -> PlayerSystemControlsHostView {
        let view = PlayerSystemControlsHostView()
        view.onScreenChange = { [weak controller] volumeView, screen in
            controller?.attach(volumeView: volumeView, screen: screen)
        }
        controller.attach(
            volumeView: view.volumeView,
            screen: view.window?.windowScene?.screen
        )
        return view
    }

    func updateUIView(_ uiView: PlayerSystemControlsHostView, context _: Context) {
        controller.attach(
            volumeView: uiView.volumeView,
            screen: uiView.window?.windowScene?.screen
        )
    }
}

final class PlayerSystemControlsHostView: UIView {
    static let hiddenVolumeViewFrame = CGRect(x: 0, y: 0, width: 120, height: 40)

    static func configureHiddenVolumeView(_ volumeView: MPVolumeView) {
        volumeView.showsVolumeSlider = true
        volumeView.isUserInteractionEnabled = false
        volumeView.isHidden = false
        volumeView.alpha = 1.0
        volumeView.backgroundColor = .clear
        volumeView.tintColor = .clear
        volumeView.setMinimumVolumeSliderImage(UIImage(), for: .normal)
        volumeView.setMaximumVolumeSliderImage(UIImage(), for: .normal)
        volumeView.setVolumeThumbImage(UIImage(), for: .normal)
    }

    let volumeView = MPVolumeView(frame: PlayerSystemControlsHostView.hiddenVolumeViewFrame)
    var onScreenChange: ((MPVolumeView, UIScreen?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        alpha = 1.0
        Self.configureHiddenVolumeView(volumeView)
        addSubview(volumeView)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        volumeView.frame = Self.hiddenVolumeViewFrame
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onScreenChange?(volumeView, window?.windowScene?.screen)
    }
}
