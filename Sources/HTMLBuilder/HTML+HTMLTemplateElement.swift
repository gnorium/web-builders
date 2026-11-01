import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  /// `<template>`: markup the page carries inert—never rendered, never
  /// matched by a query of the document—for the client to stamp out
  /// (its `innerHTML` is its content's markup).
  public class HTMLTemplateElement: HTMLElement, @unchecked Sendable {
    public init(@HTMLBuilder content: () -> [DOM.Node] = { [] }) {
      super.init("template") { content() }
    }
    public override init(id: Int32) { super.init(id: id) }
  }
}

public func template(@HTMLBuilder content: () -> [DOM.Node] = { [] }) -> HTML.HTMLTemplateElement {
  HTML.HTMLTemplateElement(content: content)
}
