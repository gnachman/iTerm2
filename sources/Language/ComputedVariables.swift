//
//  ComputedVariables.swift
//  iTerm2SharedARC
//
//  A nonterminal variable whose target is computed each time it's read
//  instead of being stored. It owns nothing and is never saved, so whatever
//  backs it (an identifier, say) is the only state.
//
//  Install it with install(in:name:). When the resolver's answer may have
//  changed, call invalidate() so references through it re-resolve. A
//  reference made while the target is missing is linked to this entry and is
//  notified when invalidate() is called.
//

import Foundation

@objc(iTermComputedVariables)
final class ComputedVariables: iTermWeakVariables {
    private let resolver: () -> iTermVariables?
    private weak var container: iTermVariables?
    private var name: String?

    @objc(initWithResolver:)
    init(resolver: @escaping () -> iTermVariables?) {
        self.resolver = resolver
        super.init()
    }

    required init?(coder: NSCoder) {
        // Computed values are never saved.
        return nil
    }

    override var variables: iTermVariables? {
        resolver()
    }

    override var isComputed: Bool {
        true
    }

    override var description: String {
        "<ComputedVariables: \(Unmanaged.passUnretained(self).toOpaque()) name=\(name ?? "(none)")>"
    }

    @objc(installInVariables:name:)
    func install(in container: iTermVariables, name: String) {
        it_assert(self.container == nil, "Computed value \(name) installed twice")
        self.container = container
        self.name = name
        container.setComputedValue(self, forVariableNamed: name)
    }

    @objc
    func uninstall() {
        guard let container, let name else {
            return
        }
        self.container = nil
        self.name = nil
        if container.rawValue(forVariableName: name) as AnyObject? === self {
            container.setComputedValue(nil, forVariableNamed: name)
        }
    }

    @objc
    func invalidate() {
        guard let container, let name else {
            return
        }
        container.computedValueDidChange(forVariableNamed: name)
    }
}
