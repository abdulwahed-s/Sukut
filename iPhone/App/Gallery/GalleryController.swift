import Photos
import PhotosUI
import SwiftUI
import UIKit

/// The person's videos. A tap plays one, or with `choose` picks several for "Filter a file".
/// Keeps Photos' lazy fetch result, even for very large libraries.
final class GalleryController: UICollectionViewController, PHPhotoLibraryChangeObserver {
    private(set) var videos = PHFetchResult<PHAsset>()
    private let images = PHCachingImageManager()
    private var access: PHAuthorizationStatus?
    private let chooseMore = L("Choose more videos", "اختيار مقاطع أخرى")
    private let choose: (([PHAsset]) -> Void)?
    /// The picked videos in the order they were picked, by their Photos name, because places change with the library.
    private var picked: [String] = []
    var hasPicked: Bool { !picked.isEmpty }

    init(choose: (([PHAsset]) -> Void)? = nil) {
        self.choose = choose
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let large = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            let columns = max(large ? 2 : 3, Int(width / (large ? 185 : 130)))
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1))
            let item = NSCollectionLayoutItem(layoutSize: size)
            item.contentInsets = .init(top: 1, leading: 1, bottom: 1, trailing: 1)
            let row = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalWidth(1 / CGFloat(columns)))
            return NSCollectionLayoutSection(group: .horizontal(layoutSize: row, repeatingSubitem: item, count: columns))
        }
        super.init(collectionViewLayout: layout)
        title = choose == nil ? L("Gallery", "المعرض") : L("Choose videos", "اختيار المقاطع")
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        // iOS's notice for an empty Gallery cannot scroll, so its button would leave a small screen.
        view.maximumContentSizeCategory = .accessibilityMedium
        collectionView.backgroundColor = Theme.page
        collectionView.tintColor = Theme.accent
        collectionView.semanticContentAttribute = arabic ? .forceRightToLeft : .forceLeftToRight
        collectionView.register(VideoCell.self, forCellWithReuseIdentifier: "video")
        navigationController?.navigationBar.tintColor = Theme.accent
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        close.accessibilityLabel = L("Close", "إغلاق")
        close.accessibilityIdentifier = "close-gallery"
        navigationItem.leftBarButtonItem = close
        collectionView.allowsMultipleSelection = choose != nil
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (gallery: GalleryController, _) in
            gallery.collectionViewLayout.invalidateLayout()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(refreshAccess),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        refreshAccess()
        if access == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
                DispatchQueue.main.async { self?.refreshAccess() }
            }
        }
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    @objc private func refreshAccess() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access != status else { return }
        if access == .authorized || access == .limited { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
        access = status
        showButtons()
        if status == .authorized || status == .limited {
            PHPhotoLibrary.shared().register(self)
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            display(PHAsset.fetchAssets(with: .video, options: options))
        } else {
            display(PHFetchResult<PHAsset>())
        }
    }

    private func showButtons() {
        var buttons: [UIBarButtonItem] = []
        if choose != nil, access == .authorized || access == .limited {
            let add = UIBarButtonItem(title: picked.isEmpty ? L("Add", "إضافة") : L("Add (\(picked.count))", "إضافة (\(picked.count))"), primaryAction: UIAction { [weak self] _ in self?.finish() })
            add.style = .prominent
            add.tintColor = Theme.accent
            add.isEnabled = !picked.isEmpty
            add.accessibilityIdentifier = "add-videos"
            buttons.append(add)
        }
        if access == .limited {
            let more = choose == nil ? UIBarButtonItem(title: L("Choose more", "اختيار المزيد"), primaryAction: chooseAction()) : UIBarButtonItem(image: UIImage(systemName: "photo.badge.plus"), primaryAction: chooseAction())
            more.accessibilityLabel = chooseMore
            buttons.append(more)
        }
        navigationItem.rightBarButtonItems = buttons
    }

    private func finish() {
        guard let choose, !picked.isEmpty else { return }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: picked, options: nil)
        var videos: [String: PHAsset] = [:]
        found.enumerateObjects { video, _, _ in videos[video.localIdentifier] = video }
        let chosen = picked.compactMap { videos[$0] }
        picked = []  // a second quick tap
        dismiss(animated: true) { choose(chosen) }
    }

    private func chooseAction() -> UIAction {
        UIAction { [weak self] _ in
            if let self { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) }
        }
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard videos.count == 0 else { contentUnavailableConfiguration = nil; return }
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(systemName: "film")
        empty.imageProperties.tintColor = Theme.accent
        empty.button = .filled()
        empty.button.baseForegroundColor = UIColor(Color.ink)
        empty.button.baseBackgroundColor = Theme.accent
        empty.secondaryTextProperties.color = UIColor(Color.detail)  // iOS's own gray is too pale here
        switch access {
        case .notDetermined, nil:
            empty = .loading()
            empty.text = L("Waiting for Photos access…", "بانتظار السماح بالوصول إلى الصور…")
        case .authorized:
            empty.text = L("No videos yet", "لا توجد مقاطع فيديو بعد")
            empty.secondaryText = L("Videos you add to Photos will appear here.", "ستظهر هنا مقاطع الفيديو التي تضيفها إلى تطبيق الصور.")
        case .limited:
            empty.text = L("No videos selected", "لم تختر أي فيديو")
            empty.button.title = chooseMore
            empty.buttonProperties.primaryAction = chooseAction()
        case .restricted:
            empty.text = L("Photos access is restricted", "الوصول إلى الصور مقيّد")
            empty.secondaryText = L("This iPhone doesn’t allow Sukut to access Photos.", "لا تسمح قيود الجهاز لسُكوت بالوصول إلى الصور.")
        default:
            empty.image = UIImage(systemName: "photo.badge.exclamationmark")
            empty.text = L("Allow access to videos", "السماح بالوصول إلى مقاطع الفيديو")
            empty.secondaryText = L("In Settings, tap Photos and choose the videos Sukut can play.", "في الإعدادات، اضغط على «الصور» واختر مقاطع الفيديو التي يمكن لسُكوت تشغيلها.")
            empty.button.title = L("Open Settings", "فتح الإعدادات")
            empty.buttonProperties.primaryAction = UIAction { _ in UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
        }
        contentUnavailableConfiguration = empty
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.access == PHPhotoLibrary.authorizationStatus(for: .readWrite) else { return self.refreshAccess() }
            if let details = change.changeDetails(for: self.videos) {
                self.display(details.fetchResultAfterChanges, changes: details)
            }
        }
    }

    /// At the top, show new arrivals. Elsewhere keep a surviving thumbnail at the same height.
    private func display(_ result: PHFetchResult<PHAsset>, changes: PHFetchResultChangeDetails<PHAsset>? = nil) {
        let grid = collectionView!
        var position: (IndexPath, CGFloat)?
        if grid.contentOffset.y > -grid.adjustedContentInset.top + 1 {
            for path in grid.indexPathsForVisibleItems.sorted() where path.item < videos.count {
                let next = result.index(of: videos[path.item])
                if next != NSNotFound, let frame = grid.layoutAttributesForItem(at: path)?.frame {
                    position = (IndexPath(item: next, section: 0), frame.minY - grid.contentOffset.y)
                    break
                }
            }
        }
        if let changes, changes.hasIncrementalChanges {
            // PhotoKit reports deletions in old coordinates and insertions in new ones.
            UIView.performWithoutAnimation {
                grid.performBatchUpdates {
                    videos = result
                    if let removed = changes.removedIndexes { grid.deleteItems(at: removed.map { IndexPath(item: $0, section: 0) }) }
                    if let added = changes.insertedIndexes { grid.insertItems(at: added.map { IndexPath(item: $0, section: 0) }) }
                    changes.enumerateMoves { from, to in
                        grid.moveItem(at: IndexPath(item: from, section: 0), to: IndexPath(item: to, section: 0))
                    }
                }
                // An edit can also move a video. Locate it in the new result before refreshing.
                for asset in changes.changedObjects {
                    let index = result.index(of: asset)
                    guard index != NSNotFound, let cell = grid.cellForItem(at: IndexPath(item: index, section: 0)) as? VideoCell else { continue }
                    cell.show(asset, using: images)
                }
            }
        } else {
            videos = result
            grid.reloadData()
        }
        setNeedsUpdateContentUnavailableConfiguration()
        if choose != nil {
            // A video that was deleted meanwhile can't be added.
            let still = PHAsset.fetchAssets(withLocalIdentifiers: picked, options: nil)
            var names = Set<String>()
            still.enumerateObjects { video, _, _ in names.insert(video.localIdentifier) }
            picked.removeAll { !names.contains($0) }
            showButtons()
        }
        if let (path, offset) = position {
            grid.layoutIfNeeded()
            guard let frame = grid.layoutAttributesForItem(at: path)?.frame else { return }
            let end = grid.contentSize.height + grid.adjustedContentInset.bottom - grid.bounds.height
            grid.contentOffset.y = max(-grid.adjustedContentInset.top, min(end, frame.minY - offset))
        }
    }

    override func collectionView(_ view: UICollectionView, numberOfItemsInSection section: Int) -> Int { videos.count }
    override func collectionView(_ view: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        view.dequeueReusableCell(withReuseIdentifier: "video", for: path)
    }
    override func collectionView(_ view: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt path: IndexPath) {
        let video = videos[path.item]
        (cell as? VideoCell)?.show(video, using: images)
        // Loading the grid again forgets the selection.
        guard choose != nil, picked.contains(video.localIdentifier) != cell.isSelected else { return }
        if cell.isSelected { view.deselectItem(at: path, animated: false) } else { view.selectItem(at: path, animated: false, scrollPosition: []) }
    }
    override func collectionView(_ view: UICollectionView, didDeselectItemAt path: IndexPath) {
        picked.removeAll { $0 == videos[path.item].localIdentifier }
        showButtons()
    }
    override func collectionView(_ view: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt path: IndexPath) {
        (cell as? VideoCell)?.cancel()
    }
    override func collectionView(_ view: UICollectionView, didSelectItemAt path: IndexPath) {
        guard choose == nil else {
            picked.append(videos[path.item].localIdentifier)
            return showButtons()
        }
        view.deselectItem(at: path, animated: true)
        play(path.item)
    }

    @discardableResult func play(_ index: Int) -> VideoController {
        if let open = presentedViewController as? VideoController { return open }  // a second quick tap
        let player = VideoController(source: .photos(videos[index]))
        present(player, animated: true)
        return player
    }
}

private final class VideoCell: UICollectionViewCell {
    private let image = UIImageView()
    private let badge = UILabel()
    private let unavailable = UIImageView()
    private let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [UIColor(Color.ink), Theme.accent])))
    private weak var manager: PHImageManager?
    private var request: PHImageRequestID?
    private var generation = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.backgroundColor = .secondarySystemBackground
        unavailable.tintColor = .secondaryLabel
        badge.font = .preferredFont(forTextStyle: .caption1)
        badge.adjustsFontForContentSizeCategory = true
        badge.adjustsFontSizeToFitWidth = true
        badge.minimumScaleFactor = 0.55
        badge.textAlignment = .center
        badge.textColor = .white
        badge.backgroundColor = .black.withAlphaComponent(0.75)
        badge.layer.cornerRadius = 6
        badge.clipsToBounds = true
        check.isHidden = true
        check.preferredSymbolConfiguration = check.image?.symbolConfiguration?.applying(UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold))
        for part in [image, unavailable, badge, check] as [UIView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
        }
        NSLayoutConstraint.activate([
            image.topAnchor.constraint(equalTo: contentView.topAnchor), image.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), image.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            unavailable.centerXAnchor.constraint(equalTo: image.centerXAnchor), unavailable.centerYAnchor.constraint(equalTo: image.centerYAnchor),
            check.topAnchor.constraint(equalTo: image.topAnchor, constant: 6), check.leadingAnchor.constraint(equalTo: image.leadingAnchor, constant: 6),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: image.leadingAnchor, constant: 5),
            badge.trailingAnchor.constraint(equalTo: image.trailingAnchor, constant: -5), badge.bottomAnchor.constraint(equalTo: image.bottomAnchor, constant: -5)
        ])
    }
    required init?(coder: NSCoder) { nil }

    /// Only cells that can be picked stay selected.
    override var isSelected: Bool {
        didSet {
            check.isHidden = !isSelected
            image.alpha = isSelected ? 0.6 : 1
            if isSelected { accessibilityTraits.insert(.selected) } else { accessibilityTraits.remove(.selected) }
        }
    }

    func cancel() {
        generation += 1
        if let request { manager?.cancelImageRequest(request) }
        request = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancel()
        image.image = nil
        unavailable.image = nil
    }

    func show(_ asset: PHAsset, using images: PHImageManager) {
        cancel()
        let seconds = max(1, asset.duration.rounded())
        let duration = Duration.seconds(seconds)
        let locale = shownLocale
        let length = duration.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond).locale(locale))
        badge.text = " " + isolated(length) + " "
        let spoken = duration.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
        let date = asset.creationDate?.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(locale))
        accessibilityLabel = [L("Video", "فيديو"), spoken, date].compactMap { $0 }.joined(separator: L(", ", "، "))

        manager = images
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        let side = max(160, bounds.width) * traitCollection.displayScale
        request = images.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill,
                                      options: options) { [weak self, generation] result, info in
            guard let self, generation == self.generation else { return }
            if let result {
                self.image.image = result
                self.unavailable.image = nil
            } else if self.image.image == nil {
                let cloud = info?[PHImageResultIsInCloudKey] as? Bool == true
                self.unavailable.image = UIImage(systemName: cloud ? "icloud" : "film")
            }
        }
    }
}
