//
//  AppearancePanesPage.swift
//  iTerm2
//
//  Settings > Appearance > Panes.
//

import AppKit

final class AppearancePanesPage: SettingsPage {
    static let identifier = "appearance.panes"
    static let title = LocalizedStringResource("Settings.Appearance.Panes",
                                               defaultValue: "Panes",
                                               comment: "Title of the Panes tab in Settings > Appearance")
    static let scope = SettingReference.Scope.global

    /// The most a margin can be, in points.
    static let maximumMargin = 100

    init() {}

    func define() -> [SettingsNode] {
        [
            .row(LocalizedStringResource("Settings.Appearance.Panes.PerPaneUI",
                                         defaultValue: "Per-pane UI:",
                                         comment: "Label for settings about what each split pane shows of its own"), [
                .checkbox(LocalizedStringResource("Settings.Appearance.Panes.ShowPaneTitles",
                                                  defaultValue: "Show per-pane title bars",
                                                  comment: "Checkbox: whether each split pane has a title bar"),
                          .showPaneTitles)
                    .xib("showPaneTitles")
                    .onChange(Self.refreshTerminals)
                    .refinedBy([
                        .checkbox(LocalizedStringResource("Settings.Appearance.Panes.ShowPaneTitlesEvenIfOnlyOnePane",
                                                          defaultValue: "…even if there is only one pane",
                                                          comment: "Checkbox under “Show per-pane title bars”: whether a tab with only one pane shows its title bar too"),
                                  .showPaneTitlesEvenIfOnlyOnePane)
                            .xib("showPaneTitlesEvenIfOnlyOnePane")
                            .onChange(Self.refreshTerminals),
                    ]),
                .checkbox(LocalizedStringResource("Settings.Appearance.Panes.SeparateStatusBarsPerPane",
                                                  defaultValue: "Separate status bars per pane",
                                                  comment: "Checkbox: whether each split pane has its own status bar"),
                          .separateStatusBarsPerPane)
                    .xib("perPaneStatusBars")
                    .onChange(Self.refreshTerminals),
                .checkbox(LocalizedStringResource("Settings.Appearance.Panes.PerPaneBackgroundImage",
                                                  defaultValue: "Separate background images per pane",
                                                  comment: "Checkbox: whether each split pane draws its own background image, rather than one image across the window"),
                          .perPaneBackgroundImage)
                    .xib("separateBackgroundImages")
                    .onChange(Self.refreshTerminals),
            ]),
            .row(LocalizedStringResource("Settings.Appearance.Panes.SideMargins",
                                         defaultValue: "Side margins:",
                                         comment: "Label for the space, in points, between a pane's left and right edges and its text"),
                 .textField(.terminalMargin, range: 0...Self.maximumMargin)
                    .stepper()
                    .xib("sideMargins", label: "sideMarginsLabel", stepper: "sideMarginsStepper")
                    .onChange(Self.refreshTerminals)),
            .row(LocalizedStringResource("Settings.Appearance.Panes.TopBottomMargins",
                                         defaultValue: "Top & bottom margins:",
                                         comment: "Label for the space, in points, between a pane's top and bottom edges and its text"),
                 .textField(.terminalVMargin, range: 0...Self.maximumMargin)
                    .stepper()
                    .xib("topBottomMargins", label: "topBottomMarginsLabel", stepper: "topBottomMarginsStepper")
                    .onChange(Self.refreshTerminals)),
        ]
    }

    /// Terminals redraw with the new layout.
    private static func refreshTerminals(_ context: SettingsNodeContext) {
        NotificationCenter.default.post(name: .refreshTerminal, object: nil)
    }
}
