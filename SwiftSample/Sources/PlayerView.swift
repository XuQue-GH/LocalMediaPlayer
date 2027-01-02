import SwiftUI
import UIKit
import AVFoundation

/// SwiftUI 壳里嵌 UIKit 播放页：手势、图层、模糊背景都归 UIKit 管。
struct PlayerView: UIViewControllerRepresentable {
    let url: URL
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> PlayerViewController {
        PlayerViewController(url: url, onClose: onClose)
    }

    func updateUIViewController(_ vc: PlayerViewController, context: Context) {}
}

final class PlayerViewController: UIViewController {
    private let url: URL
    private let onClose: () -> Void
    private var player: AVPlayer!
    private var mainLayer: AVPlayerLayer!
    private var bgLayer: AVPlayerLayer!
    private var timeObserver: Any?
    private var speed: Float = 1.0
    private var controlsVisible = true

    private let centerButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private let speedButton = UIButton(type: .system)
    private let slider = UISlider()
    private let timeLabel = UILabel()
    private let bottomBar = UIView()
    private let errorLabel = UILabel()
    private var statusObservation: NSKeyValueObservation?

    init(url: URL, onClose: @escaping () -> Void) {
        self.url = url
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    override var prefersStatusBarHidden: Bool { !controlsVisible }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let item = AVPlayerItem(url: url)
        NotificationCenter.default.addObserver(
            self, selector: #selector(playbackEnded),
            name: .AVPlayerItemDidPlayToEndTime, object: item)
        player = AVPlayer(playerItem: item)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                self?.errorLabel.isHidden = false
                if self?.controlsVisible == false { self?.toggleControls() }
            }
        }

        // 背景：第二层实时画面 + 模糊，和正式版 1.5.3 同一条路，不碰主画面
        bgLayer = AVPlayerLayer(player: player)
        bgLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(bgLayer)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blur)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        mainLayer = AVPlayerLayer(player: player)
        mainLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(mainLayer)

        buildControls()
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleControls))
        tap.delegate = self
        view.addGestureRecognizer(tap)

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            self?.refreshProgress(time)
        }
        player.play()
        refreshCenterButton()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        bgLayer.frame = view.bounds
        mainLayer.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        player.pause()
        statusObservation?.invalidate()
        statusObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        NotificationCenter.default.removeObserver(self)
    }

    private func buildControls() {
        centerButton.tintColor = .white
        centerButton.addTarget(self, action: #selector(centerTapped), for: .touchUpInside)
        centerButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(centerButton)

        closeButton.setImage(UIImage(systemName: "xmark.circle.fill",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 26)),
                             for: .normal)
        closeButton.tintColor = .white
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeButton)

        speedButton.tintColor = .white
        speedButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
        speedButton.showsMenuAsPrimaryAction = true
        speedButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(speedButton)
        refreshSpeedMenu()

        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottomBar)
        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        slider.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(slider)
        timeLabel.textColor = .white
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        timeLabel.text = "0:00 / 0:00"
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(timeLabel)

        errorLabel.text = "这个文件播不了（编码不支持或文件损坏）"
        errorLabel.textColor = .white
        errorLabel.font = .systemFont(ofSize: 15, weight: .medium)
        errorLabel.textAlignment = .center
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorLabel)

        NSLayoutConstraint.activate([
            centerButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            centerButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            centerButton.widthAnchor.constraint(equalToConstant: 76),
            centerButton.heightAnchor.constraint(equalToConstant: 76),

            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),

            speedButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            speedButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            speedButton.heightAnchor.constraint(equalToConstant: 44),

            bottomBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            bottomBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            slider.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: timeLabel.leadingAnchor, constant: -10),
            slider.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            timeLabel.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 36),

            errorLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 64),
            errorLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            errorLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func refreshCenterButton() {
        let playing = player.rate > 0
        let name = playing ? "pause.circle.fill" : "play.circle.fill"
        centerButton.setImage(
            UIImage(systemName: name,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 64)),
            for: .normal)
    }

    private func refreshSpeedMenu() {
        speedButton.setTitle(speed == 1 ? "倍速" : String(format: "%g×", speed), for: .normal)
        let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
        speedButton.menu = UIMenu(title: "倍速", children: speeds.map { value in
            UIAction(title: String(format: "%g×", value),
                     state: value == speed ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.speed = value
                if self.player.rate > 0 { self.player.rate = value }
                self.refreshSpeedMenu()
            }
        })
    }

    private func refreshProgress(_ time: CMTime) {
        guard let item = player.currentItem else { return }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return }
        if !slider.isTracking {
            slider.value = Float(time.seconds / duration)
        }
        timeLabel.text = "\(format(time.seconds)) / \(format(duration))"
    }

    private func format(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    @objc private func centerTapped() {
        if player.rate > 0 {
            player.pause()
        } else {
            if let item = player.currentItem,
               item.currentTime() >= item.duration {
                player.seek(to: .zero)
            }
            player.rate = speed
        }
        refreshCenterButton()
    }

    @objc private func playbackEnded() {
        refreshCenterButton()
        if !controlsVisible { toggleControls() }
    }

    @objc private func closeTapped() { onClose() }

    @objc private func sliderChanged() {
        guard let item = player.currentItem else { return }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return }
        let target = CMTime(seconds: Double(slider.value) * duration, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    @objc private func toggleControls() {
        controlsVisible.toggle()
        let alpha: CGFloat = controlsVisible ? 1 : 0
        UIView.animate(withDuration: 0.2) {
            self.centerButton.alpha = alpha
            self.closeButton.alpha = alpha
            self.speedButton.alpha = alpha
            self.bottomBar.alpha = alpha
        }
        setNeedsStatusBarAppearanceUpdate()
    }
}


extension PlayerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }
}
