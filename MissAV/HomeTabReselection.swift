import SwiftUI
import UIKit

/// TabView's selection binding reports changes. The system tab controller also reports taps on its selected tab.
struct HomeTabReselection: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.action = action
        observer.attachIfVisible()
    }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) { observer.detach() }

    final class Observer: UIViewController, UITabBarControllerDelegate {
        var action: (() -> Void)?
        private weak var owner: UITabBarController?
        nonisolated(unsafe) private weak var downstream: UITabBarControllerDelegate?
        private var visible = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            visible = true
            attachIfVisible()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            visible = false
            detach()
        }

        func attachIfVisible() {
            guard visible, let tabs = tabBarController, tabs.delegate !== self else { return }
            owner = tabs
            downstream = tabs.delegate
            tabs.delegate = self
        }

        func detach() {
            if let owner, owner.delegate === self { owner.delegate = downstream }
            owner = nil
            downstream = nil
        }

        func tabBarController(_ tabs: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
            if tab === tabs.tabs.first, tab === tabs.selectedTab {
                action?()
                return false
            }
            if let result = downstream?.tabBarController?(tabs, shouldSelectTab: tab) { return result }
            if let target = tab.viewController { return downstream?.tabBarController?(tabs, shouldSelect: target) ?? true }
            return true
        }

        func tabBarController(_ tabs: UITabBarController, shouldSelect target: UIViewController) -> Bool {
            if tabs.selectedIndex == 0, target === tabs.selectedViewController {
                action?()
                return false
            }
            return downstream?.tabBarController?(tabs, shouldSelect: target) ?? true
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || downstream?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if let downstream, downstream.responds(to: selector) { return downstream }
            return super.forwardingTarget(for: selector)
        }
    }
}
