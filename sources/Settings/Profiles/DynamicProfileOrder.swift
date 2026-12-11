//
//  DynamicProfileOrder.swift
//  iTerm2SharedARC
//
//  The order to load dynamic profiles in. Loading one copies what it doesn't set from its parent
//  as the parent is then, so a parent that's also dynamic has to be loaded first.
//

import Foundation

@objc(iTermDynamicProfileOrder)
final class DynamicProfileOrder: NSObject {
    /// `profiles` with each one after its parent, and otherwise in the same order. A profile that
    /// names no parent inherits from the default profile. Where profiles are each other's
    /// ancestors, no order is right, and one of them is arbitrarily first.
    @objc(profilesWithParentsFirst:defaultProfileGUID:)
    static func parentsFirst(_ profiles: [[AnyHashable: Any]], defaultProfileGUID: String?) -> [[AnyHashable: Any]] {
        var indexByGUID = [String: Int]()
        var indexesByName = [String: [Int]]()
        for (index, profile) in profiles.enumerated() {
            if let guid = profile[KEY_GUID] as? String {
                indexByGUID[guid] = index
            }
            if let name = profile[KEY_NAME] as? String {
                indexesByName[name, default: []].append(index)
            }
        }

        func parentIndexes(of profile: [AnyHashable: Any]) -> [Int] {
            let guid = profile[KEY_DYNAMIC_PROFILE_PARENT_GUID] as? String
            let name = profile[KEY_DYNAMIC_PROFILE_PARENT_NAME] as? String
            if guid == nil, name == nil {
                return defaultProfileGUID.flatMap { indexByGUID[$0] }.map { [$0] } ?? []
            }
            if let guid, let index = indexByGUID[guid] {
                return [index]
            }
            // Which of several with the same name is the parent depends on the profile model.
            return name.flatMap { indexesByName[$0] } ?? []
        }

        var result = [[AnyHashable: Any]]()
        var visited = Set<Int>()
        func visit(_ index: Int) {
            guard visited.insert(index).inserted else {
                return
            }
            parentIndexes(of: profiles[index]).forEach(visit)
            result.append(profiles[index])
        }
        profiles.indices.forEach(visit)
        return result
    }
}
