//
//  ProfilesWebPreferencesViewController.swift
//  iTerm2
//
//  Created by George Nachman on 6/26/25.
//

@objc(ProfilesWebPreferencesViewController)
class ProfilesWebPreferencesViewController: iTermProfilePreferencesBaseViewController {
    @IBOutlet var browserPageZoom: NSSlider!
    @IBOutlet var devNullMode: NSButton!
    @IBOutlet var enableInstantReplay: NSButton!

    override init(nibName nibNameOrNil: NSNib.Name?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // Defined by ProfilesWebPage. The outlets above are found by name from its nodes.
    private var page: SettingsLegacyPageHost?

    override func awakeFromNib() {
        let host = SettingsLegacyPageHost(pageIdentifier: ProfilesWebPage.identifier, container: self)
        host.bind()
        page = host
    }
}
