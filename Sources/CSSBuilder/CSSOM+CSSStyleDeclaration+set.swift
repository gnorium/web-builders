import CSSOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension CSSOM.CSSStyleDeclaration {
  public func set(_ property: CSS.Property) {
    setProperty(property.property, property.value, property.isImportant ? "important" : "")
  }

  public func append(_ property: CSS.Property) {
    appendProperty(property.property, property.value, property.isImportant ? "important" : "")
  }
}
