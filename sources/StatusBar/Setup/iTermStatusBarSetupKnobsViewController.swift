//
//  iTermStatusBarSetupKnobsViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

import AppKit

// The view controller of the status bar setup's Configure Component sheet.
// It makes one child view controller for each of a component's knobs,
// stacks their views in one column with their controls lined up, and writes
// the edited values back to the knobs and the component when asked to
// commit.
@objc(iTermStatusBarSetupKnobsViewController)
class iTermStatusBarSetupKnobsViewController: NSViewController {
    // The space between the controls and the edges of the view.
    private static let margin: CGFloat = 5
    // The vertical space between two knobs' controls.
    private static let spacing: CGFloat = 5
    private static let minimumWidth: CGFloat = 150

    // The component's knobs in reverse order. The controls are stacked
    // upward from the bottom of the view, whose y axis points up, so the
    // component's first knob is shown at the top.
    @objc let knobs: [iTermStatusBarComponentKnob]

    private let component: iTermStatusBarComponent

    // One control for each knob, in the order of `knobs`.
    private var viewControllers: [NSViewController & iTermStatusBarKnobViewController] = []

    // The view's size, computed once from the controls' sizes.
    private var size = NSSize.zero

    // The largest distance from a control's view's left edge to its control.
    // Each control's view is moved right by the difference between this and
    // its own distance, so that all the controls start at the same x.
    private var maxControlOffset: CGFloat = 0

    // Makes the controls for the component's knobs, each showing the value
    // saved in the component's configuration or, without one, the knob's
    // default, and computes the view's size from them.
    @objc(initWithComponent:profileType:)
    init(component: iTermStatusBarComponent, profileType: ProfileType) {
        it_betaAssert(Thread.isMainThread, "The knobs view controller is made on the main thread only")
        self.component = component
        knobs = component.statusBarComponentKnobs().reversed()
        super.init(nibName: nil, bundle: nil)

        // A profile edited by hand could hold something other than a
        // dictionary here; it is then treated as having no saved values.
        let savedValues = component.configuration[.knobValues] as? [String: Any] ?? [:]
        for knob in knobs {
            if let saved = savedValues[knob.key] {
                knob.value = saved
            }
        }

        size.height = Self.margin * 2
        var maxControlWidth: CGFloat = 0
        viewControllers = knobs.map { knob in
            let viewController = Self.newViewController(for: knob, profileType: profileType)
            addChild(viewController)
            if let helpURL = Self.helpURL(of: knob) {
                viewController.setHelp(helpURL)
            }
            // Reading the view loads it, so the control's outlets exist before
            // its label and value are set. loadViewIfNeeded() would say this
            // directly but needs macOS 14.
            _ = viewController.view
            viewController.setDescription(knob.labelText ?? "", placeholder: knob.placeholder ?? "")
            viewController.setValue(knob.value)
            let controlOffset = viewController.controlOffset()
            let frame = viewController.view.frame
            maxControlWidth = max(frame.width - controlOffset, maxControlWidth)
            size.height += frame.height
            maxControlOffset = max(maxControlOffset, controlOffset)
            return viewController
        }
        size.width = max(Self.minimumWidth, maxControlOffset + maxControlWidth + Self.margin * 2)
        if !viewControllers.isEmpty {
            size.height += Self.spacing * CGFloat(viewControllers.count - 1)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("iTermStatusBarSetupKnobsViewController is not loaded from a nib")
    }

    // The view is made at the size computed from the controls.
    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: size))
    }

    // The size computed from the controls. The setup sheet sizes the view to
    // it. A value set from outside is passed to NSViewController but does not
    // change what this getter returns.
    override var preferredContentSize: NSSize {
        get {
            return size
        }
        set {
            super.preferredContentSize = newValue
        }
    }

    override func viewDidLoad() {
        it_betaAssert(Thread.isMainThread, "The knobs view controller's view loads on the main thread only")
        super.viewDidLoad()
        for viewController in viewControllers {
            view.addSubview(viewController.view)
        }
        layoutSubviews()
    }

    // Writes each control's value to its knob and gives the component the
    // knobs' values.
    @objc func commit() {
        it_betaAssert(Thread.isMainThread, "The knobs view controller commits on the main thread only")
        for (knob, viewController) in zip(knobs, viewControllers) {
            knob.value = viewController.value()
        }
        component.statusBarComponentSetKnobValues(knobValues)
    }

    // Each knob's key with its value, for the knobs that have a value. When
    // two knobs share a key, the value of the one earlier in `knobs` is kept.
    @objc var knobValues: [AnyHashable: Any] {
        var values: [AnyHashable: Any] = [:]
        for knob in knobs where values[knob.key] == nil {
            if let value = knob.value {
                values[knob.key] = value
            }
        }
        return values
    }

    // Stacks the controls' views from the bottom of the view, a margin from
    // its edge and `spacing` apart, each moved right so that its control
    // starts at the largest control offset.
    private func layoutSubviews() {
        var y = Self.margin
        for viewController in viewControllers {
            let x = maxControlOffset - viewController.controlOffset() + Self.margin
            let controlView = viewController.view
            controlView.frame = NSRect(x: x,
                                       y: y,
                                       width: controlView.frame.width,
                                       height: controlView.frame.height)
            y += controlView.frame.height + Self.spacing
        }
    }

    // The control for a knob of each type.
    private static func newViewController(for knob: iTermStatusBarComponentKnob,
                                          profileType: ProfileType) -> NSViewController & iTermStatusBarKnobViewController {
        switch knob.type {
        case .checkbox:
            return iTermStatusBarKnobCheckboxViewController()
        case .text:
            return iTermStatusBarKnobTextViewController()
        case .double:
            return iTermStatusBarKnobNumericViewController()
        case .color:
            return iTermStatusBarKnobColorViewController()
        case .action:
            return iTermStatusBarKnobActionViewController(profileType: profileType)
        case .invocation:
            return iTermStatusBarKnobTextViewController(invocationSuggester: ())
        case .font:
            return StatusBarKnobFontViewController()
        @unknown default:
            it_fatalError("Unknown status bar knob type \(knob.type.rawValue)")
        }
    }

    // The knob's help page, or nil for a knob without one, which is most of
    // them. The knob's header declares helpURL nonnull, so reading the
    // property directly would bridge a missing URL to a URL value and trap;
    // key-value coding returns it as an optional object instead.
    // SWIFT-MIGRATION-SHIM: iTermStatusBarComponentKnob declares helpURL nonnull, but it is nil unless a component sets it.
    private static func helpURL(of knob: iTermStatusBarComponentKnob) -> URL? {
        return knob.value(forKey: #keyPath(iTermStatusBarComponentKnob.helpURL)) as? URL
    }
}
