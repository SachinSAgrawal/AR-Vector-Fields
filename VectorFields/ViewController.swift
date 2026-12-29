//
//  ViewController.swift
//  VectorFields
//
//  Created by Sachin Agrawal on 5/1/24.
//

import UIKit
import SceneKit
import ARKit
import AVFoundation
import ImageIO

class ViewController: UIViewController, ARSCNViewDelegate {

    @IBOutlet var sceneView: ARSCNView!
    @IBOutlet var textField: UITextField!
    @IBOutlet weak var thicknessSlider: UISlider!
    @IBOutlet weak var lengthSlider: UISlider!
    @IBOutlet weak var thicknessLabel: UILabel!
    @IBOutlet weak var lengthLabel: UILabel!

    var arrowThickness: CGFloat = 0.01
    var arrowLengthScale: CGFloat = 0.1

    private var textFieldBackgroundView: UIVisualEffectView?
    private var controlsBackgroundView: UIVisualEffectView?
    private var suppressTextFieldChangeHandling: Bool = false

    // Share one unit sized geometry between every arrow and scale each node to size
    private let arrowShaftGeometry = SCNCylinder(radius: 1, height: 1)
    private let arrowHeadGeometry = SCNCone(topRadius: 0, bottomRadius: 1, height: 1)

    // Hold the parts of an arrow the sliders resize so dragging never rebuilds the scene
    private struct Arrow {
        let shaftNode: SCNNode
        let headNode: SCNNode
        let magnitude: Float
    }

    private var arrows: [Arrow] = []
    private var appliedThickness: CGFloat = -1
    private var appliedLengthScale: CGFloat = -1

    // MARK: View Loaded
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Set the view's delegate
        sceneView.delegate = self
        
        // Show statistics such as fps and timing information in Debug builds only
        #if DEBUG
        sceneView.showsStatistics = true
        #endif
        
        // Create a new scene
        let scene = SCNScene()
        
        // Set the scene to the view
        sceneView.scene = scene
        
        // Show world origin for debugging
//        sceneView.debugOptions = [.showWorldOrigin]
        
        // Enable default lighting
        sceneView.autoenablesDefaultLighting = true
        
        // Setup the text field
        textField.becomeFirstResponder()
        textField.delegate = self
        textField.layer.cornerRadius = 8.0
        textField.layer.masksToBounds = true
        textField.textColor = .white
        textField.tintColor = .white
        
        // Ensure the Done key is always enabled
        textField.returnKeyType = .done
        textField.enablesReturnKeyAutomatically = false
        
        // Set placeholder color to be visible on the glass
        if let placeholder = textField.placeholder, !placeholder.isEmpty {
            textField.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: UIColor(white: 1.0, alpha: 0.7)])
        }

        // Initialize sliders and set to fire continuously
        thicknessSlider?.minimumValue = 0.001
        thicknessSlider?.maximumValue = 0.05
        thicknessSlider?.value = Float(arrowThickness)
        thicknessSlider?.isContinuous = true

        lengthSlider?.minimumValue = 0.02
        lengthSlider?.maximumValue = 0.5
        lengthSlider?.value = Float(arrowLengthScale)
        lengthSlider?.isContinuous = true

        // Configure all labels to avoid truncation
        let allLabels: [UILabel?] = [thicknessLabel, lengthLabel]
        for lbl in allLabels {
            lbl?.adjustsFontForContentSizeCategory = true
            lbl?.adjustsFontSizeToFitWidth = true
            lbl?.minimumScaleFactor = 0.6
            lbl?.numberOfLines = 0
            lbl?.lineBreakMode = .byWordWrapping

            // Soften the label edges since the panel behind the controls carries the contrast
            lbl?.textColor = .white
            lbl?.layer.shadowColor = UIColor.black.cgColor
            lbl?.layer.shadowOpacity = 0.7
            lbl?.layer.shadowOffset = .zero
            lbl?.layer.shadowRadius = 3.0
            lbl?.layer.masksToBounds = false
        }

        // Initialize label text with keys and numbers
        thicknessLabel?.text = String(format: "Thickness: %.3f", arrowThickness)
        lengthLabel?.text = String(format: "Length: %.3f", arrowLengthScale)

        // Wire up programmatic targets so behavior doesn't strictly depend on storyboard connections
        thicknessSlider?.addTarget(self, action: #selector(sliderValueChanged(_:)), for: .valueChanged)
        thicknessSlider?.addTarget(self, action: #selector(sliderTouchEnded(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        lengthSlider?.addTarget(self, action: #selector(sliderValueChanged(_:)), for: .valueChanged)
        lengthSlider?.addTarget(self, action: #selector(sliderTouchEnded(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        
        // Show initial popup
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.viewLoadedInitialPopup()
        }
        
        // Render the grid and add it to the scene
        let gridNode = renderGrid()
        sceneView.scene.rootNode.addChildNode(gridNode)
    }
    
    override func viewDidLayoutSubviews() {
         super.viewDidLayoutSubviews()
         configureTextFieldBackgroundIfNeeded()
         configureControlsBackgroundIfNeeded()
     }
 
    // Build a dark tinted backdrop so the white control text stays legible over any camera feed
    private func makeBackdropEffect() -> UIVisualEffect {
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = UIColor(white: 0.0, alpha: 0.45)
            glass.isInteractive = false
            return glass
        }

        return UIBlurEffect(style: .systemMaterialDark)
    }

    // Insert a panel directly behind a control and pad it out by the given inset
    private func installBackdrop(behind view: UIView, inset: CGFloat = 0, cornerRadius: CGFloat) -> UIVisualEffectView? {
        guard let parent = view.superview else { return nil }

        let backdrop = UIVisualEffectView(effect: makeBackdropEffect())
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        parent.insertSubview(backdrop, belowSubview: view)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: -inset),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: inset),
            backdrop.topAnchor.constraint(equalTo: view.topAnchor, constant: -inset),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: inset)
        ])

        backdrop.layer.cornerRadius = cornerRadius
        backdrop.layer.masksToBounds = true

        return backdrop
    }

    // Put the effect panel behind the text field so it reads against the camera feed
    private func configureTextFieldBackgroundIfNeeded() {
        guard textFieldBackgroundView == nil else { return }
        guard let backdrop = installBackdrop(behind: textField, cornerRadius: textField.layer.cornerRadius) else { return }

        textField.backgroundColor = .clear
        textFieldBackgroundView = backdrop
    }

    // Put one panel behind the whole cluster of labels and sliders
    private func configureControlsBackgroundIfNeeded() {
        guard controlsBackgroundView == nil else { return }

        // Reach the stack view through a label rather than adding another outlet to the storyboard
        guard let cluster = lengthLabel?.superview as? UIStackView else { return }

        controlsBackgroundView = installBackdrop(behind: cluster, inset: 12, cornerRadius: 18)
    }

    // Resize every arrow in place using its scale transform
    private func applyArrowDimensions(force: Bool = false) {
        // Ignore the duplicate event that arrives from wiring each slider up twice
        guard force || arrowThickness != appliedThickness || arrowLengthScale != appliedLengthScale else { return }

        appliedThickness = arrowThickness
        appliedLengthScale = arrowLengthScale

        // Size the head from the thickness alone so it does not grow with the shaft
        let headHeight = arrowThickness * 5.0
        let headRadius = arrowThickness * 2.5

        for arrow in arrows {
            // Only the shaft is proportional to the magnitude of the vector
            let shaftLength = arrowLengthScale * CGFloat(arrow.magnitude)

            arrow.shaftNode.scale = SCNVector3(Float(arrowThickness), Float(shaftLength), Float(arrowThickness))
            arrow.headNode.scale = SCNVector3(Float(headRadius), Float(headHeight), Float(headRadius))
            arrow.headNode.position = SCNVector3(0, Float(shaftLength / 2.0) + Float(headHeight / 2.0), 0)
        }
    }
    
    // MARK: Popups
    
    // Replace an alert that is already up since presenting on top of one does nothing
    private func presentAlert(_ alertController: UIAlertController) {
        // Session callbacks carry no promise of arriving on the main thread
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.presentAlert(alertController)
            }
            return
        }

        if let existing = presentedViewController {
            existing.dismiss(animated: false) { [weak self] in
                self?.present(alertController, animated: true, completion: nil)
            }
        } else {
            present(alertController, animated: true, completion: nil)
        }
    }

    // Single function to show a popup with a custom message
    func showPopup(_ message: String, title: String) {
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alertController.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
        presentAlert(alertController)
    }

    // Send the user somewhere useful rather than leaving them on a dead end
    private func showCameraAccessAlert(_ message: String, canOpenSettings: Bool = true) {
        let alertController = UIAlertController(title: "Camera Access Needed", message: message, preferredStyle: .alert)

        if canOpenSettings, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            alertController.addAction(UIAlertAction(title: "Open Settings", style: .default) { _ in
                UIApplication.shared.open(settingsURL)
            })
        }

        alertController.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
        presentAlert(alertController)
    }

    // Function to display the initial popup when the view loads
    func viewLoadedInitialPopup() {
        showPopup("Please enter a vector field into the text box to get started.", title: "Welcome")
    }
    
    // Action method triggered when the text field's content changes
    @IBAction func textFieldChanged(_ sender: Any) {
        // If suppression flag is set, clear it and ignore this change
        if suppressTextFieldChangeHandling {
            suppressTextFieldChangeHandling = false
            return
        }

        rebuildVectorField()
    }

    // Clear the existing arrows and graph whatever the text field currently holds
    private func rebuildVectorField() {
        // Remove existing arrows only and preserve grid
        sceneView.scene.rootNode.enumerateChildNodes { (node, _) in
            if node.name == "arrow" {
                node.removeFromParentNode()
            }
        }

        arrows.removeAll()

        // Create arrows based on the new vector field function
        createVectorField()
    }
    
    // MARK: Slider Actions
    
    // Update the label in real time as the thickness slider changes
    @IBAction func thicknessSliderChanged(_ sender: UISlider) {
        arrowThickness = CGFloat(sender.value)
        thicknessLabel?.text = String(format: "Thickness: %.3f", sender.value)
        applyArrowDimensions()
    }

    // Update the label in real time as the length slider changes
    @IBAction func lengthSliderChanged(_ sender: UISlider) {
        arrowLengthScale = CGFloat(sender.value)
        lengthLabel?.text = String(format: "Length: %.3f", sender.value)
        applyArrowDimensions()
    }

    // Resize the arrows as the value moves regardless of the storyboard wiring
    @objc func sliderValueChanged(_ sender: UISlider) {
        if sender === thicknessSlider {
            arrowThickness = CGFloat(sender.value)
            thicknessLabel?.text = String(format: "Thickness: %.3f", sender.value)
        } else if sender === lengthSlider {
            arrowLengthScale = CGFloat(sender.value)
            lengthLabel?.text = String(format: "Length: %.3f", sender.value)
        }

        applyArrowDimensions()
    }

    // Apply the final value once the user lifts off in case the last event was missed
    @objc func sliderTouchEnded(_ sender: UISlider) {
        if sender === thicknessSlider {
            arrowThickness = CGFloat(sender.value)
            thicknessLabel?.text = String(format: "Thickness: %.3f", sender.value)
        } else if sender === lengthSlider {
            arrowLengthScale = CGFloat(sender.value)
            lengthLabel?.text = String(format: "Length: %.3f", sender.value)
        }

        applyArrowDimensions()
    }
    
    // MARK: Render Grid
    
    // Function that renders a grid with defined axes
    func renderGrid() -> SCNNode {
        // Constants to define the grid
        let gridSpacing: CGFloat = 0.5

        let width = CGFloat(4)
        let height = CGFloat(4)
        
        // Initiate the grid node
        let gridNode = SCNNode()
        gridNode.position = SCNVector3(-width/2, 0, -height/2)
        gridNode.name = "grid"

        // Calculate the number of lines required
        let linesX = Int(width / gridSpacing)
        let linesZ = Int(height / gridSpacing)

        // Create lines in X direction
        for i in 0...linesX {
            let lineNode = createLineNode(length: height, thickness: 0.003, color: UIColor.gray)
            // Round positionX to the nearest meter
            let positionX = round(gridSpacing * CGFloat(i) / gridSpacing) * gridSpacing
            lineNode.position = SCNVector3(positionX, 0, height / 2)
            gridNode.addChildNode(lineNode)
        }

        // Create lines in Z direction
        for j in 0...linesZ {
            let lineNode = createLineNode(length: width, thickness: 0.003, color: UIColor.gray)
            // Round positionZ to the nearest meter
            let positionZ = round(gridSpacing * CGFloat(j) / gridSpacing) * gridSpacing
            lineNode.position = SCNVector3(width / 2, 0, positionZ)
            lineNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
            gridNode.addChildNode(lineNode)
        }
        
        // Create main x axis
        let xNode = createLineNode(length: width, thickness: 0.008, color: UIColor.red)
        xNode.position = SCNVector3(width/2, 0, height/2)
        gridNode.addChildNode(xNode)
        
        // Create main y axis
        let yNode = createLineNode(length: width, thickness: 0.008, color: UIColor.green)
        yNode.eulerAngles = SCNVector3(0, CGFloat.pi / 2, 0)
        yNode.position = SCNVector3(width/2, 0, height/2)
        gridNode.addChildNode(yNode)
        
        // Create main z axis
        let zNode = createLineNode(length: width, thickness: 0.008, color: UIColor.blue)
        zNode.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2)
        zNode.position = SCNVector3(width/2, 0, height/2)
        gridNode.addChildNode(zNode)
        
        return gridNode
    }
    
    // Create the line itself based on parameters passed in
    func createLineNode(length: CGFloat, thickness: CGFloat, color: UIColor) -> SCNNode {
        let line = SCNCylinder(radius: thickness, height: length)
        line.firstMaterial?.diffuse.contents = color

        let lineNode = SCNNode(geometry: line)
        lineNode.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)

        return lineNode
    }
    
    // MARK: Vector Field
    
    // Function to create the vector field based on the user input
    func createVectorField() {
        // Check if there is a valid vector field input
        guard let vectorField = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !vectorField.isEmpty else {
            return
        }

        // Split the input into its three components and repair what can be repaired
        let parsed: ExpressionSyntax.Components
        do {
            parsed = try ExpressionSyntax.components(of: vectorField)
        } catch {
            showPopup(error.localizedDescription, title: "Invalid")
            return
        }

        // Parse each component once up front instead of again at every grid point
        var compiled: [CompiledExpression] = []
        for (index, expression) in parsed.expressions.enumerated() {
            do {
                compiled.append(try ExpressionParser.compile(expression))
            } catch {
                let description = error.localizedDescription
                showPopup("Component \(index + 1), \"\(expression)\", could not be read. \(description)", title: "Invalid")
                return
            }
        }

        // Function representing the vector field or nil where the field is undefined
        func vectorFieldFunction(x: Float, y: Float, z: Float) -> SCNVector3? {
            // Evaluate each component of the vector field at the given point
            let values = compiled.compactMap { $0.value(x: Double(x), y: Double(y), z: Double(z)) }
            guard values.count == compiled.count else { return nil }

            // Narrowing to Float can overflow to infinity even when the Double was finite
            let components = values.map { Float($0) }
            guard components.allSatisfy({ $0.isFinite }) else { return nil }

            // Create a SCNVector3 representing the components of the vector field at the given point
            return SCNVector3(components[0], components[1], components[2])
        }

        // Define the parameters of the vector field
        let gridSize = 4

        // MARK: Iterations

        // Create arrows for each point in the vector field
        for x in -gridSize...gridSize {
            for y in -gridSize...gridSize {
                for z in -gridSize...gridSize {
                    // Calculate the vector at the current point in the vector field grid
                    guard let vectorAtPoint = vectorFieldFunction(x: Float(x), y: Float(y), z: Float(z)) else {
                        // Skip this point because the field is undefined here
                        continue
                    }

                    // Calculate the magnitude of the vector at the current point
                    let magnitude = sqrt(pow(vectorAtPoint.x, 2) + pow(vectorAtPoint.y, 2) + pow(vectorAtPoint.z, 2))

                    // Skip a zero vector since it has no direction to point in
                    guard magnitude > 0 else { continue }

                    // Define the position of the arrow in the scene
                    let position = SCNVector3(Float(x) / 2, Float(y) / 2, Float(z) / 2)

                    // Calculate the resultant vector by adding the position vector to the vector at the current point
                    let resultantVector = SCNVector3(position.x + vectorAtPoint.x, position.y + vectorAtPoint.y, position.z + vectorAtPoint.z)

                    // Create the shaft and the head from the shared unit geometry
                    let cylinderNode = SCNNode(geometry: arrowShaftGeometry)
                    let coneNode = SCNNode(geometry: arrowHeadGeometry)

                    // Group the cylinder and cone to form the arrow
                    let arrowNode = SCNNode()
                    arrowNode.name = "arrow"
                    arrowNode.addChildNode(cylinderNode)
                    arrowNode.addChildNode(coneNode)

                    // Set the position of the arrow node to the current point in the vector field grid
                    arrowNode.position = position

                    // Orient the arrow node to look towards the direction of the resultant vector
                    arrowNode.look(at: resultantVector, up: SCNVector3(0,1,0), localFront: SCNVector3(0,1,0))

                    // Add the arrow to the scene
                    sceneView.scene.rootNode.addChildNode(arrowNode)
                    arrows.append(Arrow(shaftNode: cylinderNode, headNode: coneNode, magnitude: magnitude))
                }
            }
        }

        // Give every arrow its size now that the whole field has been built
        applyArrowDimensions(force: true)

        // Let the user know if the field read fine but had nothing to show
        if arrows.isEmpty {
            showPopup("That field is zero or undefined at every point on the grid, so there is nothing to draw.", title: "Notice")
            return
        }

        // Otherwise mention anything that was quietly corrected in the input
        if !parsed.notes.isEmpty {
            showPopup(parsed.notes.joined(separator: " "), title: "Notice")
        }
    }
    
    // MARK: AR Session

    private static let cameraDeniedMessage = "Vector Fields uses the camera to place the vector field in the room around you. Without it there is nothing to draw on. You can grant access in Settings."

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Explain the empty camera feed instead of leaving the user staring at it
        guard cameraAccessIsUsable() else { return }

        runARSession()
    }

    // Build the configuration in one place so starting and restarting stay in sync
    private func makeARConfiguration() -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()

        // Enable people occlusion only where the device actually supports it
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            configuration.frameSemantics.insert(.personSegmentationWithDepth)
        }

        // Allow for detection of a marker but carry on without one if the group is missing
        if let referenceImages = ARReferenceImage.referenceImages(inGroupNamed: "AR Resources", bundle: nil) {
            configuration.detectionImages = referenceImages
            configuration.maximumNumberOfTrackedImages = 1
        }

        return configuration
    }

    // Run the view's session and start tracking over when recovering from an interruption
    private func runARSession(resetTracking: Bool = false) {
        let options: ARSession.RunOptions = resetTracking ? [.resetTracking, .removeExistingAnchors] : []
        sceneView.session.run(makeARConfiguration(), options: options)
    }

    // Handle only refusals since ARKit raises its own prompt the first time around
    private func cameraAccessIsUsable() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized, .notDetermined:
            return true
        case .denied:
            showCameraAccessAlert(Self.cameraDeniedMessage)
            return false
        case .restricted:
            showCameraAccessAlert("Camera access is restricted on this device, so the vector field cannot be shown in augmented reality.", canOpenSettings: false)
            return false
        @unknown default:
            return true
        }
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        
        // Pause the view's session
        sceneView.session.pause()
    }

    // MARK: View Delegate
    
    // Override to create and configure nodes for anchors added to the view's session.
    func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        guard let imageAnchor = anchor as? ARImageAnchor else { return }
    
        // Move the world origin to center of image
        DispatchQueue.main.async {
            self.sceneView.session.setWorldOrigin(relativeTransform: imageAnchor.transform)
        }
    }
    
    // Turn a failed session into an explanation rather than a black screen
    func session(_ session: ARSession, didFailWithError error: Error) {
        guard let arError = error as? ARError else {
            showPopup(error.localizedDescription, title: "Session Error")
            return
        }

        switch arError.code {
        case .cameraUnauthorized:
            showCameraAccessAlert(Self.cameraDeniedMessage)
        case .unsupportedConfiguration:
            showCameraAccessAlert("This device cannot run the augmented reality session needed to show the vector field.", canOpenSettings: false)
        case .sensorUnavailable, .sensorFailed:
            showPopup("The camera or motion sensors are unavailable right now, so tracking has stopped.", title: "Session Error")
        default:
            showPopup(arError.localizedDescription, title: "Session Error")
        }
    }
    
    func sessionWasInterrupted(_ session: ARSession) {
        // Ignore the interruption since the stale tracking is dealt with once it ends
    }
    
    func sessionInterruptionEnded(_ session: ARSession) {
        // Start tracking over since the world origin no longer lines up with the room
        DispatchQueue.main.async { [weak self] in
            self?.runARSession(resetTracking: true)
        }
    }

    // MARK: Celebration

    // The rickroll data set in the catalog gives the card its picture, and the card reads fine without one
    private static let beat: TimeInterval = 0.45, beats = 6
    private static let cardTag = 1987

    // The constant upward field is the one that, by construction, never lets you down
    private func fieldNeverLetsYouDown(_ input: String) -> Bool {
        let stripped = input.lowercased().filter { !$0.isWhitespace }
        return stripped == "0,1,0" || stripped == "(0,1,0)"
    }

    // Bob every arrow in turn so the movement travels outward from the origin as a wave
    private func celebrate() {
        sceneView.scene.rootNode.enumerateChildNodes { node, _ in
            guard node.name == "arrow" else { return }
            // Move in the parent's space, since look(at:) left each arrow's own axes rotated
            let up = SCNAction.moveBy(x: 0, y: 0.08, z: 0, duration: Self.beat)
            up.timingMode = .easeInEaseOut
            let delay = TimeInterval(abs(node.position.x) + abs(node.position.z)) * 0.25
            node.runAction(.sequence([.wait(duration: delay), .repeat(.sequence([up, up.reversed()]), count: Self.beats)]))
        }

        showCelebrationCard()
    }

    private func showCelebrationCard() {
        dismissCelebrationCard()

        let card = UIVisualEffectView(effect: makeBackdropEffect())
        card.tag = Self.cardTag
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer.cornerRadius = 18
        card.layer.masksToBounds = true
        card.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissCelebrationCard)))
        view.addSubview(card)

        let text = NSMutableAttributedString(string: "Never Gonna Give You Up\n\n", attributes: [.font: UIFont.preferredFont(forTextStyle: .headline), .foregroundColor: UIColor.white])
        text.append(NSAttributedString(string: "Never gonna let you down, never gonna run around and desert you.\n\nEvery arrow points straight up, so this one keeps its promise.", attributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.white]))

        let label = UILabel()
        label.attributedText = text
        label.numberOfLines = 0
        label.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [label])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(stack)

        // The picture is optional, so the card still reads as a joke without one
        if let image = rickrollImage() {
            let art = UIImageView(image: image)
            art.contentMode = .scaleAspectFit
            art.layer.cornerRadius = 12
            art.layer.masksToBounds = true
            NSLayoutConstraint.activate([art.widthAnchor.constraint(equalToConstant: 200), art.heightAnchor.constraint(equalToConstant: 200)])
            stack.insertArrangedSubview(art, at: 0)
        }

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            // Ride above centre so the card clears the slider panel along the bottom
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -50),
            // Cap the text, since a centred stack sizes its rows to their own width rather than wrapping
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
            stack.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -18),
            stack.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -18)
        ])

        // Take the card away on its own in case the tap never comes
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.beat * 2 * TimeInterval(Self.beats) + 1.5) { [weak self] in self?.dismissCelebrationCard() }
    }

    // Clear the tag first so the delayed call cannot dismiss a card that replaced this one
    @objc private func dismissCelebrationCard() {
        guard let card = view.viewWithTag(Self.cardTag) else { return }
        card.tag = 0
        UIView.animate(withDuration: 0.25) { card.alpha = 0 } completion: { _ in card.removeFromSuperview() }
    }

    // Assemble the rickroll data set into an animated image, or nil when the catalog has no such entry
    private func rickrollImage() -> UIImage? {
        guard let asset = NSDataAsset(name: "rickroll"),
              let source = CGImageSourceCreateWithData(asset.data as CFData, nil) else { return nil }
        // Decode at twice the card's 200pt box rather than full size, which would hold 37 MB of bitmaps
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 400] as CFDictionary
        let frames = (0..<CGImageSourceGetCount(source)).compactMap {
            CGImageSourceCreateThumbnailAtIndex(source, $0, options).map(UIImage.init(cgImage:))
        }

        // Every frame of the bundled GIF is held for 0.05s, so no need to read each delay back out
        return frames.isEmpty ? nil : UIImage.animatedImage(with: frames, duration: Double(frames.count) * 0.05)
    }
}

// MARK: Extension

// Dismisses the keyboard when the return key is pressed
extension ViewController: UITextFieldDelegate {
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
         // Show a popup if the user hasn't inputted anything
         let trimmed = textField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
         if trimmed.isEmpty {
             // Remove any currently displayed vector arrows
             sceneView.scene.rootNode.enumerateChildNodes { (node, _) in
                 if node.name == "arrow" {
                     node.removeFromParentNode()
                 }
             }
             
             // Dismiss keyboard so the popup doesn't leave it shown or cause it to reappear
             suppressTextFieldChangeHandling = true
             textField.resignFirstResponder()
             showPopup("No vector field has been inputted. Please try again.", title: "Notice")
             return true
         }

        // Otherwise dismiss the keyboard and proceed
        textField.resignFirstResponder()

        // Reward the one field that points up at every single point on the grid
        if fieldNeverLetsYouDown(trimmed) { celebrate() }

        // Print the text content of the text field
        print("\(trimmed)")
        return true
    }
}
