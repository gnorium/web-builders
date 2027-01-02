import CSSBuilder
import DOMBuilder
import EmbeddedSwiftUtilities
import WebTypes

extension HTML {
  /// `<template>`: markup the page carries inert—never rendered, never
  /// matched by a query of the document—for the client to stamp out
  /// (its `innerHTML` is its content's markup).
  public class HTMLTemplateElement: HTMLElement {
    public init(@HTMLBuilder content: () -> [DOM.Node] = { [] }) {
      super.init("template") { content() }
    }
    public override init(id: Int32) { super.init(id: id) }

    /// The template's inert `DocumentFragment` content (`HTMLTemplateElement.content`).
    public var content: DOM.DocumentFragment {
      #if CLIENT
        if id >= 0, let liveContent = DOM.Element.templateContentFragment(for: id) {
          return liveContent
        }
      #endif
      return DOM.DocumentFragment(children)
    }
  }
}

public func template(@HTMLBuilder content: () -> [DOM.Node] = { [] }) -> HTML.HTMLTemplateElement {
  HTML.HTMLTemplateElement(content: content)
}
