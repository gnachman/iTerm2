//
//  iTermRootTerminalView+LeftTabBarWidth.swift
//  iTerm2SharedARC
//

import AppKit

extension iTermRootTerminalView {
    // When the left tab bar width setting changes, as when a script sets it,
    // open windows take the new width. Dragging the tab bar's edge saves the
    // setting without posting this notification, so it changes only the
    // window being dragged.
    @objc func observeLeftTabBarWidthSetting() {
        iTermPreferenceDidChangeNotification.subscribe(self) { [weak self] notification in
            guard notification.key == kPreferenceKeyLeftTabBarWidth, let self else {
                return
            }
            leftTabBarWidthSettingDidChange()
        }
    }

    private func leftTabBarWidthSettingDidChange() {
        let width = iTermPreferences.double(forKey: kPreferenceKeyLeftTabBarWidth).rounded()
        DLog("Left tab bar width setting changed to \(width)")
        guard let delegate, width != leftTabBarPreferredWidth else {
            return
        }
        setLeftTabBarPreferredWidthWithoutLayout(width)
        let position = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition))
        guard position == .leftTab || position == .rightTab else {
            // Used when the tab bar moves to the side.
            return
        }
        layoutSubviews()
        // As at the end of a drag.
        delegate.rootTerminalViewDidResizeContentArea()
    }
}
