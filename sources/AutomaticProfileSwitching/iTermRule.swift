//
//  iTermRule.swift
//  iTerm
//
//  Created by George Nachman on 6/24/14.
//

import Foundation

// One automatic profile switching rule, parsed from the text a user enters
// in a profile, and its score against a session's host, user, path and job.
@objc(iTermRule)
class iTermRule: NSObject {
    @objc private(set) var username: String?
    @objc private(set) var hostname: String?
    @objc private(set) var path: String?
    @objc private(set) var job: String?
    @objc private(set) var expression: String?

    private var stickyStorage = false

    // A sticky rule's profile is switched back to later when no rule matches.
    @objc(sticky) private(set) var isSticky: Bool {
        @objc(isSticky) get {
            stickyStorage
        }
        set {
            stickyStorage = newValue
        }
    }

    // Parses a rule. Any rule may begin with ! to make it sticky. The forms are:
    //   hostname
    //   username@
    //   username@hostname
    //   username@hostname:path
    //   username@*:path
    //   hostname:path
    //   /path
    //   &job
    //   hostname&job
    //   username@&job
    //   username@hostname&job
    //   username@hostname:path&job
    //   username@*:path&job
    //   hostname:path&job
    //   /path&job
    //   {expression}
    // A nil string gives a rule with no parts, which scores 0.
    @objc(ruleWithString:)
    class func rule(with string: String?) -> iTermRule {
        let rule = iTermRule()
        rule.parse(string)
        return rule
    }

    // SWIFT-MIGRATION-IUO: Swift callers test the result for nil, as they did with the implicitly unwrapped result of +ruleWithString:.
    convenience init!(string: String?) {
        self.init()
        parse(string)
    }

    // The rule text is examined as an NSString for three reasons: its
    // offsets are UTF-16 code units; its search does not find a delimiter
    // that a combining mark follows, where a search of the code units would;
    // and its -hasPrefix: and -hasSuffix: compare code units for a string
    // that Foundation made, such as one read from a profile.
    private func parse(_ string: String?) {
        guard var text = string as NSString? else {
            return
        }
        if text.hasPrefix("!") {
            isSticky = true
            text = text.substring(from: 1) as NSString
        }

        if text.hasPrefix("{") && text.hasSuffix("}") {
            expression = (text.substring(from: 1) as NSString).droppingLastCharacters(1) as String
            return
        }

        let ampersand = text.range(of: "&").location
        if ampersand != NSNotFound {
            job = text.substring(from: ampersand + 1)
            text = text.substring(to: ampersand) as NSString
        }

        // A rule that starts with / is a path, even when it holds : or @, as
        // in "/foo:bar@baz".
        if text.hasPrefix("/") {
            path = text as String
            return
        }

        let atSign = text.range(of: "@").location
        var colon = text.range(of: ":").location

        if atSign != NSNotFound {
            // user@host[:path]
            username = text.substring(to: atSign)
            if colon != NSNotFound && colon < atSign {
                // A malformed rule like foo:bar@baz has no host and no path.
                colon = NSNotFound
            } else if colon != NSNotFound {
                hostname = text.substring(with: NSRange(location: atSign + 1, length: colon - atSign - 1))
            } else {
                // user@host, or user@ with no host.
                let hostPart = text.substring(from: atSign + 1)
                if !hostPart.isEmpty {
                    hostname = hostPart
                }
            }
        }
        if colon != NSNotFound {
            // [user@]host:path
            if hostname == nil {
                let hostPart = text.substring(to: colon)
                if !hostPart.isEmpty {
                    hostname = hostPart
                }
            }
            path = text.substring(from: colon + 1)
        } else if atSign == NSNotFound && text.length > 0 {
            hostname = text as String
        }
    }

    override var description: String {
        return String(format: "<%@: %p hostname=%@ username=%@ path=%@ job=%@>",
                      NSStringFromClass(type(of: self)),
                      self,
                      hostname ?? "(null)",
                      username ?? "(null)",
                      path ?? "(null)",
                      job ?? "(null)")
    }

    // This is a monotonically increasing function whose range is [0, 1) for
    // the domain of nonnegative values. It grows very slowly so that for any
    // value of x that could be a Unix path name,
    // squash(x + 1) - squash(x) > machine_epsilon.
    @objc(squash:)
    private func squash(_ x: Double) -> Double {
        it_assert(x >= 0)
        return x / (x + 1.0)
    }

    // Returns the rule's score for a session, or 0 when the rule does not
    // match it. Higher scores are better matches.
    @objc(scoreForHostname:username:path:job:commandLine:expressionValueProvider:)
    func score(forHostname hostname: String?,
               username: String?,
               path: String?,
               job: String?,
               commandLine: String?,
               expressionValueProvider: AutomaticProfileSwitchingExpressionScoreProvider?) -> Double {
        if let expression {
            return expressionValueProvider?.score(forExpression: expression) ?? 0
        }

        let pathPartialMatchScore = 0.0
        let catchallRuleScore = 1.0
        let pathExactMatchScore = 2.0
        let userExactMatchScore = 4.0
        let jobMatchScore = 8.0
        let hostPartialMatchScore = 16.0
        let hostExactMatchScore = 32.0

        var score = 0.0

        if let ruleJob = self.job {
            if !Self.string(job, matchesGlob: ruleJob, caseSensitive: true) &&
                !Self.string(commandLine, matchesGlob: ruleJob, caseSensitive: true) {
                return 0
            }
            score += jobMatchScore
        }

        // Equality is tested on NSString because it compares UTF-16 code
        // units, so a decomposed name does not equal a precomposed one, where
        // Swift's == would find them equal. The search for * is NSString's
        // because it does not find a * that a combining mark follows.
        if let ruleHostname = self.hostname {
            let ruleHostnameText = ruleHostname as NSString
            if ruleHostnameText.range(of: "*").location == NSNotFound,
               let hostname, (hostname as NSString).isEqual(to: ruleHostname) {
                score += hostExactMatchScore
            } else if ruleHostname == "*" {
                if !haveAnyComponentBesidesHostname() {
                    // This is for backward compatibility. Previously, a hostname of * would be
                    // treated the same as not having a host name at all. That made sense from a
                    // scoring POV because you shouldn't get a higher score than a profile that
                    // doesn't specify a hostname at all, as they are exactly equivalent. However,
                    // if you specify only a hostname of * that should outrank a profile without
                    // any APS rules at all. I decided to give the lowest possible score because
                    // it's a catch-all, so any other rule should outrank it.
                    score += catchallRuleScore
                }
            } else if Self.string(hostname, matchesGlob: ruleHostname, caseSensitive: false) {
                score += hostPartialMatchScore * (1.0 + squash(Double(ruleHostnameText.length)))
            } else if ruleHostnameText.length > 0 {
                return 0
            }
        }

        if let ruleUsername = self.username,
           let username, (username as NSString).isEqual(to: ruleUsername) {
            score += userExactMatchScore
        } else if let ruleUsername = self.username, !ruleUsername.isEmpty {
            return 0
        }

        if let rulePath = self.path {
            // An augmented path ends in a / so a path glob pattern "/foo/bar/*" will match a
            // path of "/foo/bar". The regular path is also tested so that the glob pattern
            // "/foo/*" will match a path of "/foo/bar".
            let augmentedPath: String? = path.map { path in
                let pathText = path as NSString
                return pathText.hasSuffix("/") ? path : pathText.appending("/")
            }

            let rulePathText = rulePath as NSString
            if rulePathText.range(of: "*").location == NSNotFound,
               let path, (path as NSString).isEqual(to: rulePath) {
                score += pathExactMatchScore
            } else if Self.string(augmentedPath, matchesGlob: rulePath, caseSensitive: true) ||
                        Self.string(path, matchesGlob: rulePath, caseSensitive: true) {
                score += pathPartialMatchScore + squash(Double(rulePathText.length))
            } else if rulePathText.length > 0 {
                return 0
            }
        }

        return score
    }

    @objc
    private func haveAnyComponentBesidesHostname() -> Bool {
        return username != nil || path != nil || job != nil
    }

    // A nil subject matches no pattern.
    private static func string(_ subject: String?, matchesGlob pattern: String, caseSensitive: Bool) -> Bool {
        guard let subject else {
            return false
        }
        return (subject as NSString).stringMatchesGlobPattern(pattern, caseSensitive: caseSensitive)
    }
}
