import CoreMotion
import SpriteKit
import SwiftUI

struct StickerCanvasItem: Identifiable {
    let record: StickerRecord
    let image: UIImage

    var id: UUID { record.id }
}

struct StickerPoseUpdate {
    let id: UUID
    let normalizedPosition: CGPoint
    let rotation: CGFloat
}

struct StickerPhysicsView: UIViewRepresentable {
    let items: [StickerCanvasItem]
    let onPoseChange: ([StickerPoseUpdate]) -> Void
    var onDeleteRequest: ((UUID) -> Void)?
    var onSaveRequest: ((UUID) -> Void)?

    func makeUIView(context: Context) -> SKView {
        let view = DayStackSKView()
        let scene = DayStackPhysicsScene()
        scene.scaleMode = .resizeFill
        scene.backgroundColor = .clear
        scene.onPoseChange = onPoseChange
        scene.onDeleteRequest = onDeleteRequest
        scene.onSaveRequest = onSaveRequest
        view.presentScene(scene)
        return view
    }

    func updateUIView(_ view: SKView, context: Context) {
        guard let view = view as? DayStackSKView, let scene = view.scene as? DayStackPhysicsScene else { return }
        scene.onPoseChange = onPoseChange
        scene.onDeleteRequest = onDeleteRequest
        scene.onSaveRequest = onSaveRequest
        view.items = items
        view.configureSceneIfReady()
    }
}

final class DayStackSKView: SKView {
    var items: [StickerCanvasItem] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        configureSceneIfReady()
    }

    func configureSceneIfReady() {
        guard bounds.width > 0, bounds.height > 0, let scene = scene as? DayStackPhysicsScene else { return }
        scene.configure(items: items, size: bounds.size)
    }

    private func configure() {
        allowsTransparency = true
        backgroundColor = .clear
        isOpaque = false
        ignoresSiblingOrder = true
        preferredFramesPerSecond = 60
        shouldCullNonVisibleNodes = true
    }
}

final class DayStackPhysicsScene: SKScene {
    var onPoseChange: (([StickerPoseUpdate]) -> Void)?
    var onDeleteRequest: ((UUID) -> Void)?
    var onSaveRequest: ((UUID) -> Void)?

    private enum Tuning {
        // Very slow gravity — dreamy drift
        static let gravity = CGVector(dx: 0, dy: -4)
        static let tiltX: CGFloat = 3.8
        static let tiltY: CGFloat = 8.2
        static let motionInterval: TimeInterval = 1.0 / 15.0
        // Texture-based body traces the cut-out shape (ignores transparent border)
        static let alphaThreshold: Float = 0.5
        static let restitution: CGFloat = 0.08
        static let linearDamping: CGFloat = 0.86
        static let angularDamping: CGFloat = 0.80
        static let mass: CGFloat = 0.14
        static let friction: CGFloat = 0.80
        // Fresh drop launch speed
        static let dropVelocityY: ClosedRange<CGFloat> = -280 ... -160
        static let dropVelocityX: ClosedRange<CGFloat> = -22 ... 22
        static let dropAngularV: ClosedRange<CGFloat> = -0.32 ... 0.32
        static let freshDropWindow: TimeInterval = 1.0
        // Pose persistence (all stickers always dynamic → save frequently)
        static let poseCommitInterval: TimeInterval = 1.2
        static let activePoseFlushInterval: TimeInterval = 5.0
        static let poseCommitBatchLimit = 16
        // Long press
        static let longPressDelay: TimeInterval = 0.54
        // Texture cache
        static let maxTextureCacheCount = 96
    }

    private enum Category {
        static let active: UInt32 = 1 << 0
        static let boundary: UInt32 = 1 << 2
    }

    private let motionManager = CMMotionManager()
    private var nodesByID: [UUID: SKSpriteNode] = [:]
    private var selectedNode: SKSpriteNode?
    private var touchOffset = CGPoint.zero
    private var lastKnownSize = CGSize.zero

    // Delete badge flow
    private var deletePendingNode: SKSpriteNode?
    private var deletePendingID: UUID?

    // Long press
    private var longPressTimer: Timer?
    private var longPressMoved = false

    // Pose flush
    private var pendingPoseUpdates: [UUID: StickerPoseUpdate] = [:]
    private var lastPoseCommit: TimeInterval = 0
    private var lastPoseFlush: TimeInterval = 0

    // Texture cache
    private var textureCache: [String: SKTexture] = [:]
    private var textureCacheOrder: [String] = []

    override func didMove(to view: SKView) {
        physicsWorld.gravity = Tuning.gravity
        physicsWorld.speed = 1.0
        startMotion()
    }

    // MARK: - Configure

    func configure(items: [StickerCanvasItem], size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        if lastKnownSize != size {
            lastKnownSize = size
            self.size = size
            let floor = floorY(for: size.height)
            let boundary = SKPhysicsBody(edgeLoopFrom: CGRect(
                x: 8, y: floor,
                width: size.width - 16,
                height: size.height - floor - 16
            ))
            boundary.categoryBitMask = Category.boundary
            boundary.collisionBitMask = Category.active
            boundary.friction = 0.65
            boundary.restitution = Tuning.restitution
            physicsBody = boundary
        }

        let incoming = Set(items.map(\.id))
        for (id, node) in nodesByID where !incoming.contains(id) {
            node.removeFromParent()
            nodesByID[id] = nil
            if deletePendingID == id { cancelDeletePending(restorePhysics: false) }
        }

        for item in items {
            if let node = nodesByID[item.id] {
                resizeNodeIfNeeded(node, item: item, sceneSize: size, itemCount: items.count)
            } else {
                let isFresh = Date().timeIntervalSince(item.record.createdAt) < Tuning.freshDropWindow
                let node = makeNode(item: item, sceneSize: size, itemCount: items.count, isFresh: isFresh)
                nodesByID[item.id] = node
                addChild(node)
            }
        }
    }

    // MARK: - Touch Handling

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let location = touch.location(in: self)

        // Long-press action menu takes priority
        if let pendingNode = deletePendingNode, let pendingID = deletePendingID {
            if isSaveBadgeTapped(at: location, on: pendingNode) {
                HapticManager.selectionChanged()
                onSaveRequest?(pendingID)
                cancelDeletePending(restorePhysics: true)
                return
            }

            if isDeleteBadgeTapped(at: location, on: pendingNode) {
                pendingNode.run(.sequence([
                    .group([.scale(to: 0.8, duration: 0.10), .fadeOut(withDuration: 0.10)]),
                    .removeFromParent()
                ]))
                deletePendingNode = nil
                deletePendingID = nil
                onDeleteRequest?(pendingID)
                return
            }
            cancelDeletePending(restorePhysics: true)
        }

        let node = nodes(at: location)
            .compactMap { $0 as? SKSpriteNode }
            .filter { !$0.isHidden && $0.name?.hasPrefix("sticker-") == true }
            .sorted { $0.zPosition > $1.zPosition }
            .first

        selectedNode = node
        if let node {
            HapticManager.lift()
            node.removeAllActions()
            node.zPosition = 2000
            touchOffset = CGPoint(x: node.position.x - location.x, y: node.position.y - location.y)
            if let body = node.physicsBody {
                body.isDynamic = false
                disableCollisions(for: body)
            }
            node.run(.scale(to: 1.06, duration: 0.12))

            longPressMoved = false
            longPressTimer?.invalidate()
            longPressTimer = Timer.scheduledTimer(withTimeInterval: Tuning.longPressDelay, repeats: false) { [weak self] _ in
                self?.triggerLongPressDelete()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let selectedNode else { return }
        let location = touch.location(in: self)

        if !longPressMoved {
            longPressMoved = true
            longPressTimer?.invalidate()
            longPressTimer = nil
        }

        let rawX = location.x + touchOffset.x
        let rawY = location.y + touchOffset.y
        let halfW = selectedNode.size.width * 0.5
        let halfH = selectedNode.size.height * 0.5
        let floor = floorY(for: size.height)
        let clampedX = max(8 + halfW, min(size.width - 8 - halfW, rawX))
        let clampedY = max(floor + halfH, min(size.height - 16 - halfH, rawY))
        selectedNode.position = CGPoint(x: clampedX, y: clampedY)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelLongPress()
        releaseSelectedNode()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelLongPress()
        releaseSelectedNode()
    }

    private func cancelLongPress() {
        longPressTimer?.invalidate()
        longPressTimer = nil
    }

    private func triggerLongPressDelete() {
        longPressTimer = nil
        guard let node = selectedNode, let id = uuid(for: node) else { return }
        HapticManager.selectionChanged()
        deletePendingNode = node
        deletePendingID = id
        addActionMenu(to: node)
        node.run(.scale(to: 1.0, duration: 0.10))
    }

    private func releaseSelectedNode() {
        guard let node = selectedNode else { return }
        HapticManager.softTap()
        selectedNode = nil

        if node === deletePendingNode {
            node.physicsBody?.isDynamic = false
            return
        }

        let body = ensureBody(for: node)
        body.isDynamic = true
        body.velocity = .zero
        body.angularVelocity = 0
        enableCollisions(for: body)
        node.run(.scale(to: 1.0, duration: 0.10))
        enqueuePose(for: node)
        flushPendingPoseUpdates()
    }

    // MARK: - Long Press Actions

    private func addActionMenu(to node: SKSpriteNode) {
        node.childNode(withName: "sticker-action-menu")?.removeFromParent()

        let badge = SKNode()
        badge.name = "sticker-action-menu"
        badge.zPosition = 200

        badge.addChild(actionButton(
            name: "save-badge",
            title: "저장",
            fillColor: UIColor(red: 0.36, green: 0.70, blue: 0.62, alpha: 0.96),
            xOffset: -34
        ))
        badge.addChild(actionButton(
            name: "delete-badge",
            title: "삭제",
            fillColor: UIColor(red: 0.94, green: 0.24, blue: 0.26, alpha: 0.96),
            xOffset: 34
        ))
        badge.position = CGPoint(x: 0, y: node.size.height * 0.52 + 20)
        badge.setScale(0.72)
        badge.alpha = 0
        badge.run(.group([.fadeIn(withDuration: 0.14), .scale(to: 1.0, duration: 0.14)]))
        node.addChild(badge)

        node.run(.sequence([
            .rotate(byAngle: 0.06, duration: 0.07),
            .rotate(byAngle: -0.12, duration: 0.14),
            .rotate(byAngle: 0.12, duration: 0.14),
            .rotate(byAngle: -0.06, duration: 0.07)
        ]), withKey: "delete-shake")
    }

    private func actionButton(name: String, title: String, fillColor: UIColor, xOffset: CGFloat) -> SKNode {
        let button = SKNode()
        button.name = name
        button.position = CGPoint(x: xOffset, y: 0)

        let outline = SKShapeNode(rectOf: CGSize(width: 62, height: 30), cornerRadius: 15)
        outline.fillColor = UIColor.white.withAlphaComponent(0.92)
        outline.strokeColor = UIColor.white
        outline.lineWidth = 2
        outline.name = "\(name)-outline"

        let bg = SKShapeNode(rectOf: CGSize(width: 54, height: 22), cornerRadius: 11)
        bg.fillColor = fillColor
        bg.strokeColor = UIColor(white: 1, alpha: 0.48)
        bg.lineWidth = 1
        bg.name = "\(name)-bg"

        let label = SKLabelNode()
        label.text = title
        label.fontName = "AppleSDGothicNeo-ExtraBold"
        label.fontSize = 11
        label.fontColor = .white
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
        label.name = "\(name)-label"

        button.addChild(outline)
        button.addChild(bg)
        button.addChild(label)
        return button
    }

    private func cancelDeletePending(restorePhysics: Bool) {
        guard let node = deletePendingNode else { return }
        node.childNode(withName: "sticker-action-menu")?.run(.sequence([
            .fadeOut(withDuration: 0.10),
            .removeFromParent()
        ]))
        node.removeAction(forKey: "delete-shake")
        if restorePhysics {
            let body = ensureBody(for: node)
            body.isDynamic = true
            enableCollisions(for: body)
            enqueuePose(for: node)
        }
        deletePendingNode = nil
        deletePendingID = nil
    }

    private func isSaveBadgeTapped(at location: CGPoint, on node: SKSpriteNode) -> Bool {
        guard node.childNode(withName: "sticker-action-menu") != nil else { return false }
        return nodes(at: location).contains { $0.name == "save-badge-bg" || $0.name == "save-badge-label" }
    }

    private func isDeleteBadgeTapped(at location: CGPoint, on node: SKSpriteNode) -> Bool {
        guard node.childNode(withName: "sticker-action-menu") != nil else { return false }
        return nodes(at: location).contains { $0.name == "delete-badge-bg" || $0.name == "delete-badge-label" }
    }

    // MARK: - Update Loop

    override func update(_ currentTime: TimeInterval) {
        if currentTime - lastPoseFlush > Tuning.activePoseFlushInterval {
            lastPoseFlush = currentTime
            flushAllPoses()
        }
        if currentTime - lastPoseCommit > Tuning.poseCommitInterval {
            lastPoseCommit = currentTime
            flushPendingPoseUpdates()
        }
    }

    // MARK: - Node Factory

    private func makeNode(item: StickerCanvasItem, sceneSize: CGSize, itemCount: Int, isFresh: Bool) -> SKSpriteNode {
        let texture = cachedTexture(for: item, itemCount: itemCount)
        let node = SKSpriteNode(texture: texture)
        node.name = "sticker-\(item.id.uuidString)"
        node.userData = ["id": item.id.uuidString]

        let maxSide = maxStickerSide(sceneSize: sceneSize, itemCount: itemCount)
        let scale = maxSide / max(texture.size().width, texture.size().height)
        node.size = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        node.position = CGPoint(
            x: sceneSize.width * item.record.normalizedPosition.x,
            y: sceneSize.height * item.record.normalizedPosition.y
        )
        node.zRotation = CGFloat(item.record.rotation)
        node.zPosition = CGFloat(item.record.createdAt.timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))

        let body = makeBody(for: node)
        configureBody(body)
        body.isDynamic = true

        if isFresh {
            // New sticker: start near the top chrome so it visibly falls into today's canvas.
            node.position.y = min(
                sceneSize.height - node.size.height * 0.5 - 12,
                max(sceneSize.height * 0.82, node.position.y + CGFloat.random(in: 4...18))
            )
            body.velocity = CGVector(
                dx: CGFloat.random(in: Tuning.dropVelocityX),
                dy: CGFloat.random(in: Tuning.dropVelocityY)
            )
            body.angularVelocity = CGFloat.random(in: Tuning.dropAngularV)
        }
        // Saved stickers: start at saved position and gently drift due to gravity

        node.physicsBody = body
        node.alpha = 0
        node.run(.fadeIn(withDuration: 0.08))
        return node
    }

    private func resizeNodeIfNeeded(_ node: SKSpriteNode, item: StickerCanvasItem, sceneSize: CGSize, itemCount: Int) {
        guard node !== selectedNode, let texture = node.texture else { return }
        let maxSide = maxStickerSide(sceneSize: sceneSize, itemCount: itemCount)
        let scale = maxSide / max(texture.size().width, texture.size().height)
        let targetSize = CGSize(width: texture.size().width * scale, height: texture.size().height * scale)
        guard abs(node.size.width - targetSize.width) > 0.5 else { return }
        let velocity = node.physicsBody?.velocity
        let angV = node.physicsBody?.angularVelocity
        node.size = targetSize
        let body = makeBody(for: node)
        configureBody(body)
        body.velocity = velocity ?? .zero
        body.angularVelocity = angV ?? 0
        node.physicsBody = body
    }

    private func maxStickerSide(sceneSize: CGSize, itemCount: Int) -> CGFloat {
        if itemCount >= 36 { return min(sceneSize.width * 0.26, 112) }
        if itemCount >= 24 { return min(sceneSize.width * 0.30, 126) }
        return min(sceneSize.width * 0.36, 148)
    }

    private func makeBody(for node: SKSpriteNode) -> SKPhysicsBody {
        // Trace the sticker's actual (alpha) shape so only the visible cut-out collides,
        // not the transparent rectangular padding around it.
        if let texture = node.texture {
            return SKPhysicsBody(texture: texture, alphaThreshold: Tuning.alphaThreshold, size: node.size)
        }
        return SKPhysicsBody(rectangleOf: node.size)
    }

    private func configureBody(_ body: SKPhysicsBody) {
        body.allowsRotation = true
        body.friction = Tuning.friction
        body.restitution = Tuning.restitution
        body.linearDamping = Tuning.linearDamping
        body.angularDamping = Tuning.angularDamping
        body.mass = Tuning.mass
        body.usesPreciseCollisionDetection = false
        enableCollisions(for: body)
    }

    private func ensureBody(for node: SKSpriteNode) -> SKPhysicsBody {
        if let b = node.physicsBody { return b }
        let b = makeBody(for: node)
        configureBody(b)
        node.physicsBody = b
        return b
    }

    private func enableCollisions(for body: SKPhysicsBody) {
        body.categoryBitMask = Category.active
        // Collide with other stickers AND the boundary walls
        body.collisionBitMask = Category.active | Category.boundary
        body.contactTestBitMask = 0
    }

    private func disableCollisions(for body: SKPhysicsBody) {
        body.categoryBitMask = 0
        body.collisionBitMask = 0
        body.contactTestBitMask = 0
    }

    private func floorY(for sceneHeight: CGFloat) -> CGFloat {
        min(142, max(86, sceneHeight * 0.12))
    }

    // MARK: - Poses

    private func flushAllPoses() {
        guard selectedNode == nil else { return }
        for node in nodesByID.values { enqueuePose(for: node) }
    }

    private func enqueuePose(for node: SKSpriteNode) {
        guard let id = uuid(for: node), size.width > 0, size.height > 0 else { return }
        let norm = CGPoint(x: node.position.x / size.width, y: node.position.y / size.height)
        pendingPoseUpdates[id] = StickerPoseUpdate(id: id, normalizedPosition: norm, rotation: node.zRotation)
    }

    private func flushPendingPoseUpdates() {
        guard !pendingPoseUpdates.isEmpty else { return }
        let updates = Array(pendingPoseUpdates.values)
        pendingPoseUpdates.removeAll(keepingCapacity: true)
        onPoseChange?(updates)
    }

    // MARK: - Texture Cache

    private func cachedTexture(for item: StickerCanvasItem, itemCount: Int) -> SKTexture {
        let limit = itemCount >= 36 ? 224 : (itemCount >= 22 ? 288 : 336)
        let key = "\(item.record.fileName)-\(limit)"
        if let t = textureCache[key] { return t }
        let img = item.image.dayStackStickerStorageImage(maxPixelLength: CGFloat(limit))
        let texture = SKTexture(image: img)
        texture.filteringMode = .linear
        textureCache[key] = texture
        textureCacheOrder.append(key)
        if textureCacheOrder.count > Tuning.maxTextureCacheCount {
            textureCache[textureCacheOrder.removeFirst()] = nil
        }
        return texture
    }

    // MARK: - Helpers

    private func uuid(for node: SKSpriteNode) -> UUID? {
        guard let s = node.userData?["id"] as? String else { return nil }
        return UUID(uuidString: s)
    }

    // MARK: - Motion

    private func startMotion() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = Tuning.motionInterval
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let roll = max(-1.2, min(1.2, motion.attitude.roll))
            let pitch = max(-1.2, min(1.2, motion.attitude.pitch))
            self.physicsWorld.gravity = CGVector(
                dx: roll * Tuning.tiltX,
                dy: Tuning.gravity.dy - pitch * Tuning.tiltY
            )
        }
    }

    deinit {
        longPressTimer?.invalidate()
        motionManager.stopDeviceMotionUpdates()
    }
}
