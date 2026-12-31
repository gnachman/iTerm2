//
//  iTermStatusBarSetupCollectionViewItemTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarSetupCollectionViewItem, the
//  collection view item that shows one status bar component in the status
//  bar setup panel, both in the palette of available components and in the
//  layout being edited. Its view comes from
//  iTermStatusBarSetupCollectionViewItem.xib, whose File's Owner is the
//  item. The setup view controllers make items in two ways: by registering
//  the class with the collection view, which creates the item with no nib
//  name so that the nib is found by the class's name, and by creating one
//  with the nib named explicitly to measure an item's size. Nothing is put
//  on screen: no view here is in a window, so the item's rounding to the
//  backing scale falls back to whole points (round for origins, ceil for
//  sizes).
//

import XCTest
@testable import iTerm2SharedARC

final class iTermStatusBarSetupCollectionViewItemTests: XCTestCase {
    private let unitClassName = "iTermStatusBarSetupCollectionViewItem"

    // The insets of the text field inside the box, from the nib's geometry:
    // the text field sits at x=12 and the box's content view is inset by 1,
    // so the left and right insets are 11; the box is 26 points tall and
    // the text field 17, so the top and bottom insets are (26 - 17) / 2 - 1.
    private let horizontalInset: CGFloat = 11
    private let verticalInset: CGFloat = 3.5
    // The nib's box sits at y=24 and its detail label at y=7.
    private let nibBoxMinY: CGFloat = 24
    private let nibBoxHeight: CGFloat = 26
    private let nibDescriptionOrigin = NSPoint(x: -2, y: 7)

    private func makeItemFromNamedNib() -> iTermStatusBarSetupCollectionViewItem {
        return iTermStatusBarSetupCollectionViewItem(nibName: unitClassName,
                                                     bundle: Bundle(for: iTermStatusBarSetupCollectionViewItem.self))
    }

    private func loadedItem() -> iTermStatusBarSetupCollectionViewItem {
        let item = makeItemFromNamedNib()
        _ = item.view
        return item
    }

    private func outlet<T>(_ item: NSCollectionViewItem, _ key: String, as type: T.Type) throws -> T {
        return try XCTUnwrap(item.value(forKey: key) as? T, "outlet \(key)")
    }

    private func selectionView(_ item: NSCollectionViewItem) throws -> NSVisualEffectView {
        return try outlet(item, "_selectionView", as: NSVisualEffectView.self)
    }

    private func assertOutletsConnected(_ item: iTermStatusBarSetupCollectionViewItem,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) throws {
        let box = try outlet(item, "_box", as: NSBox.self)
        let boxContent = try outlet(item, "_boxContent", as: NSView.self)
        let description = try outlet(item, "_description", as: NSTextField.self)
        let selection = try selectionView(item)
        let container = try outlet(item, "_vevContainer", as: NSView.self)
        let textField = try XCTUnwrap(item.textField, file: file, line: line)
        XCTAssertTrue(box.contentView === boxContent, file: file, line: line)
        XCTAssertTrue(textField.superview === boxContent, file: file, line: line)
        XCTAssertTrue(selection.superview === container, file: file, line: line)
        XCTAssertTrue(container.superview === item.view, file: file, line: line)
        XCTAssertTrue(description.superview === item.view, file: file, line: line)
        XCTAssertTrue(box.superview === item.view, file: file, line: line)
    }

    // MARK: - The class and the nib

    // The setup view controllers register the class with the collection
    // view, which creates the item with no nib name; the view controller
    // then finds the nib by the class's runtime name. Loading it runs
    // -awakeFromNib, which hides the selection view that the nib shows.
    func testItemWithNoNibNameLoadsTheNibNamedForTheClass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString(unitClassName))
        XCTAssertTrue(cls === iTermStatusBarSetupCollectionViewItem.self)
        XCTAssertTrue(class_getSuperclass(cls) === NSCollectionViewItem.self)
        let item = iTermStatusBarSetupCollectionViewItem(nibName: nil, bundle: nil)
        _ = item.view
        try assertOutletsConnected(item)
        XCTAssertTrue(try selectionView(item).isHidden)
    }

    // The nib named explicitly, as the views' size calculation loads it,
    // connects every outlet the nib lists, and the view is the nib's.
    func testNamedNibConnectsEveryOutlet() throws {
        let item = loadedItem()
        try assertOutletsConnected(item)
        XCTAssertEqual(item.view.frame.size, NSSize(width: 280, height: 50))
        XCTAssertTrue(try selectionView(item).isHidden)
    }

    // A data source of one item, so that the collection view has an index
    // path to make an item for.
    private final class OneItemDataSource: NSObject, NSCollectionViewDataSource {
        let identifier: NSUserInterfaceItemIdentifier

        init(identifier: NSUserInterfaceItemIdentifier) {
            self.identifier = identifier
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            return 1
        }

        func collectionView(_ collectionView: NSCollectionView,
                            itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            return collectionView.makeItem(withIdentifier: identifier, for: indexPath)
        }
    }

    // A collection view that the class is registered with makes items of
    // the class, with the nib loaded.
    func testCollectionViewMakesItemsOfTheRegisteredClass() throws {
        let collectionView = NSCollectionView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        collectionView.collectionViewLayout = NSCollectionViewFlowLayout()
        let identifier = NSUserInterfaceItemIdentifier("element")
        let dataSource = OneItemDataSource(identifier: identifier)
        collectionView.dataSource = dataSource
        collectionView.register(iTermStatusBarSetupCollectionViewItem.self, forItemWithIdentifier: identifier)
        collectionView.reloadData()
        let made = collectionView.makeItem(withIdentifier: identifier, for: IndexPath(item: 0, section: 0))
        let item = try XCTUnwrap(made as? iTermStatusBarSetupCollectionViewItem)
        try assertOutletsConnected(item)
        XCTAssertTrue(try selectionView(item).isHidden)
        withExtendedLifetime(dataSource) {}
    }

    // MARK: - awakeFromNib

    func testAwakeFromNibPreparesTheViews() throws {
        let item = loadedItem()
        XCTAssertTrue(item.view.wantsLayer)
        XCTAssertFalse(item.view.autoresizesSubviews)
        let textField = try XCTUnwrap(item.textField)
        XCTAssertFalse(try XCTUnwrap(textField.superview).autoresizesSubviews)
        XCTAssertTrue(try selectionView(item).isHidden)
        let container = try outlet(item, "_vevContainer", as: NSView.self)
        XCTAssertTrue(container.wantsLayer)
        let layer = try XCTUnwrap(container.layer)
        XCTAssertEqual(layer.cornerRadius, 4.0)
        XCTAssertTrue(layer.masksToBounds)
    }

    // MARK: - detailText

    // Setting the detail text puts it in the detail label once the view is
    // loaded.
    func testDetailTextGoesToTheDetailLabel() throws {
        let item = loadedItem()
        let description = try outlet(item, "_description", as: NSTextField.self)
        item.detailText = "Shows the current directory"
        XCTAssertEqual(item.detailText, "Shows the current directory")
        XCTAssertEqual(description.stringValue, "Shows the current directory")
        item.detailText = "日本語 ☃ é"
        XCTAssertEqual(description.stringValue, "日本語 ☃ é")
        item.detailText = ""
        XCTAssertEqual(description.stringValue, "")
    }

    // Before the view is loaded the text is only remembered: setting it does
    // not load the view, and the nib's placeholder stays in the label once
    // the view loads.
    func testDetailTextBeforeTheViewLoadsIsOnlyRemembered() throws {
        let item = makeItemFromNamedNib()
        item.detailText = "Early"
        XCTAssertFalse(item.isViewLoaded)
        XCTAssertEqual(item.detailText, "Early")
        _ = item.view
        XCTAssertEqual(try outlet(item, "_description", as: NSTextField.self).stringValue, "Label")
    }

    // The property copies: a mutable string changed afterward does not
    // change the item's text.
    func testDetailTextIsCopied() throws {
        let item = loadedItem()
        let mutable = NSMutableString(string: "before")
        item.setValue(mutable, forKey: "detailText")
        mutable.setString("after")
        XCTAssertEqual(item.detailText, "before")
        XCTAssertEqual(try outlet(item, "_description", as: NSTextField.self).stringValue, "before")
    }

    // MARK: - backgroundColor

    func testBackgroundColorIsRemembered() throws {
        let item = loadedItem()
        XCTAssertNil(item.backgroundColor)
        let color = NSColor(srgbRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        item.backgroundColor = color
        XCTAssertTrue(item.backgroundColor === color)
        item.backgroundColor = nil
        XCTAssertNil(item.backgroundColor)
    }

    // Setting the background color brings the selection view up to date
    // with the selection, which matters only when the detail is hidden.
    // Here the item was selected while the detail was shown, which leaves
    // the selection view hidden; hiding the detail changes nothing by
    // itself, and the background color then shows the selection view.
    func testSettingBackgroundColorUpdatesTheSelectionView() throws {
        let item = loadedItem()
        let selection = try selectionView(item)
        item.isSelected = true
        XCTAssertTrue(selection.isHidden)
        item.hideDetail = true
        XCTAssertTrue(selection.isHidden)
        item.backgroundColor = NSColor.red
        XCTAssertFalse(selection.isHidden)
    }

    // MARK: - Selection and highlight

    // With the detail shown (the palette), selection and highlighting never
    // show the selection view.
    func testSelectionViewStaysHiddenWhileTheDetailIsShown() throws {
        let item = loadedItem()
        let selection = try selectionView(item)
        XCTAssertFalse(item.hideDetail)
        item.isSelected = true
        XCTAssertTrue(selection.isHidden)
        item.highlightState = .forSelection
        XCTAssertTrue(selection.isHidden)
        item.highlightState = .asDropTarget
        XCTAssertTrue(selection.isHidden)
    }

    // With the detail hidden (the layout being edited), the selection view
    // shows exactly while the item is selected, when no highlight says
    // otherwise.
    func testSelectionShowsTheSelectionViewWhenTheDetailIsHidden() throws {
        let item = loadedItem()
        let selection = try selectionView(item)
        item.hideDetail = true
        item.isSelected = true
        XCTAssertFalse(selection.isHidden)
        item.isSelected = false
        XCTAssertTrue(selection.isHidden)
        item.isSelected = true
        XCTAssertFalse(selection.isHidden)
    }

    // With the detail hidden and the item not selected, every highlight
    // but none shows the selection view.
    func testHighlightStatesWhenTheDetailIsHidden() throws {
        let item = loadedItem()
        let selection = try selectionView(item)
        item.hideDetail = true
        item.highlightState = .asDropTarget
        XCTAssertFalse(selection.isHidden)
        item.highlightState = .none
        XCTAssertTrue(selection.isHidden)
        item.highlightState = .forSelection
        XCTAssertFalse(selection.isHidden)
        item.highlightState = .none
        XCTAssertTrue(selection.isHidden)
        item.highlightState = .forDeselection
        XCTAssertFalse(selection.isHidden)
        item.highlightState = .none
        XCTAssertTrue(selection.isHidden)
    }

    // A selected item keeps the selection view shown whatever the highlight.
    func testSelectionWinsOverNoHighlight() throws {
        let item = loadedItem()
        let selection = try selectionView(item)
        item.hideDetail = true
        item.isSelected = true
        item.highlightState = .none
        XCTAssertFalse(selection.isHidden)
    }

    // MARK: - sizeToFit

    private struct Expected {
        var view: NSRect
        var box: NSRect
        var textField: NSRect
        var container: NSRect
        var selection: NSRect
        var description: NSRect
    }

    // The frames -sizeToFit gives, worked out from the fitting sizes of the
    // two labels and the nib's geometry. Sizes are rounded up and origins
    // rounded because no view is in a window.
    private func expectedFrames(textFit: NSSize,
                                descriptionFit: NSSize,
                                hideDetail: Bool) -> Expected {
        let descriptionWidth = hideDetail ? 0 : ceil(descriptionFit.width)
        let contentWidth = max(textFit.width, descriptionWidth)
        let totalWidth = contentWidth + 2 * horizontalInset
        let boxMinY = hideDetail ? 0 : nibBoxMinY
        let view = NSRect(x: 0, y: 0, width: ceil(totalWidth), height: ceil(boxMinY + nibBoxHeight))
        let boxWidth = textFit.width + 2 * horizontalInset
        let box = NSRect(x: ((totalWidth - boxWidth) / 2).rounded(),
                         y: boxMinY,
                         width: ceil(boxWidth),
                         height: ceil(textFit.height + 2 * verticalInset))
        let textField = NSRect(x: horizontalInset,
                               y: verticalInset.rounded(),
                               width: ceil(contentWidth),
                               height: ceil(textFit.height))
        let container = NSRect(x: 0, y: box.minY, width: view.width, height: box.height)
        let selection = NSRect(origin: .zero, size: container.size)
        let description: NSRect
        if hideDetail {
            description = NSRect(origin: nibDescriptionOrigin,
                                 size: NSSize(width: ceil(descriptionFit.width),
                                              height: ceil(descriptionFit.height)))
        } else {
            description = NSRect(x: horizontalInset,
                                 y: nibDescriptionOrigin.y,
                                 width: ceil(contentWidth),
                                 height: ceil(descriptionFit.height))
        }
        return Expected(view: view, box: box, textField: textField,
                        container: container, selection: selection,
                        description: description)
    }

    private func checkSizeToFit(text: String,
                                detail: String,
                                hideDetail: Bool,
                                file: StaticString = #filePath,
                                line: UInt = #line) throws {
        let item = loadedItem()
        let textField = try XCTUnwrap(item.textField)
        let description = try outlet(item, "_description", as: NSTextField.self)
        textField.stringValue = text
        item.detailText = detail
        item.hideDetail = hideDetail
        let textFit = textField.fittingSize
        let descriptionFit = description.fittingSize

        item.sizeToFit()

        let expected = expectedFrames(textFit: textFit,
                                      descriptionFit: descriptionFit,
                                      hideDetail: hideDetail)
        XCTAssertEqual(description.isHidden, hideDetail, file: file, line: line)
        XCTAssertEqual(item.view.frame, expected.view, "view", file: file, line: line)
        XCTAssertEqual(try outlet(item, "_box", as: NSBox.self).frame, expected.box, "box", file: file, line: line)
        XCTAssertEqual(textField.frame, expected.textField, "text field", file: file, line: line)
        XCTAssertEqual(try outlet(item, "_vevContainer", as: NSView.self).frame, expected.container,
                       "container", file: file, line: line)
        XCTAssertEqual(try selectionView(item).frame, expected.selection, "selection", file: file, line: line)
        XCTAssertEqual(description.frame, expected.description, "description", file: file, line: line)
    }

    // The palette's item: the detail is shown below the box, and the item is
    // as wide as the wider of the two labels.
    func testSizeToFitWithALongerDetail() throws {
        try checkSizeToFit(text: "Clock",
                           detail: "Shows the current date and time in a format you choose",
                           hideDetail: false)
    }

    func testSizeToFitWithALongerTitle() throws {
        try checkSizeToFit(text: "A status bar component with a long title",
                           detail: "Short",
                           hideDetail: false)
    }

    // The layout's item: the detail is hidden, the box sits at the bottom,
    // and the detail's width does not count.
    func testSizeToFitWithTheDetailHidden() throws {
        try checkSizeToFit(text: "Clock",
                           detail: "Shows the current date and time in a format you choose",
                           hideDetail: true)
    }

    // -sizeToFit loads the view when nothing has asked for it yet.
    func testSizeToFitLoadsTheView() throws {
        let item = makeItemFromNamedNib()
        XCTAssertFalse(item.isViewLoaded)
        item.sizeToFit()
        XCTAssertTrue(item.isViewLoaded)
        let box = try outlet(item, "_box", as: NSBox.self)
        XCTAssertNotEqual(box.frame.width, 280)
    }
}
