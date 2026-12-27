import UIKit

extension UITextDocumentProxy {
  /// UIKit sometimes returns nil from the Objective-C getter although Swift declares
  /// it nonoptional. Reading the property directly then crashes the keyboard.
  var currentDocument: UUID? {
    let selector = NSSelectorFromString("documentIdentifier")
    guard let object = self as? NSObject, object.responds(to: selector),
          let identifier = object.perform(selector)?.takeUnretainedValue() as? NSUUID else { return nil }
    return identifier as UUID
  }

  /// All fields that UIKit does not identify share one value.
  var stableDocument: UUID { currentDocument ?? unknownDocument }
}

private let unknownDocument = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
