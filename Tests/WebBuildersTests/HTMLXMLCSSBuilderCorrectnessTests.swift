import CSSBuilder
import CSSOMBuilder
import DOMBuilder
import HTMLBuilder
import SVGBuilder
import WebTypes
import XMLBuilder
import XCTest

final class HTMLXMLCSSBuilderCorrectnessTests: XCTestCase {

  // MARK: - DOM node subclasses, nodeType & elementFactory hooks

  func testDOMNodeSubclassesReportExactNodeTypesAndBridgedDispatch() {
    XCTAssertEqual(DOM.Element(ns: .html, tag: "div").nodeType, .elementNode)
    XCTAssertEqual(DOM.Text("hello").nodeType, .textNode)
    XCTAssertEqual(DOM.CDATASection().nodeType, .cdataSectionNode)
    XCTAssertEqual(DOM.ProcessingInstruction().nodeType, .processingInstructionNode)
    XCTAssertEqual(DOM.Comment().nodeType, .commentNode)
    XCTAssertEqual(DOM.DocumentNode().nodeType, .documentNode)
    XCTAssertEqual(DOM.DocumentType().nodeType, .documentTypeNode)
    XCTAssertEqual(DOM.DocumentFragment([]).nodeType, .documentFragmentNode)

    XCTAssertNil(DOM.Node.bridgedElement(id: -1))
    XCTAssertNil(DOM.Node.bridged(nodeType: 1, id: -1))

    let previousFactory = DOM.Node.elementFactory
    defer { DOM.Node.elementFactory = previousFactory }

    DOM.Node.elementFactory = { id in HTML.HTMLInputElement(id: id) }

    let bridgedEl = DOM.Node.bridged(nodeType: 1, id: 10)
    XCTAssertTrue(bridgedEl is HTML.HTMLInputElement)
    XCTAssertEqual(bridgedEl?.id, 10)
    XCTAssertEqual(bridgedEl?.nodeType, .elementNode)

    let bridgedText = DOM.Node.bridged(nodeType: 3, id: 11)
    XCTAssertTrue(bridgedText is DOM.Text)
    XCTAssertEqual(bridgedText?.nodeType, .textNode)

    let bridgedCDATA = DOM.Node.bridged(nodeType: 4, id: 12)
    XCTAssertTrue(bridgedCDATA is DOM.CDATASection)
    XCTAssertEqual(bridgedCDATA?.nodeType, .cdataSectionNode)

    let bridgedPI = DOM.Node.bridged(nodeType: 7, id: 13)
    XCTAssertTrue(bridgedPI is DOM.ProcessingInstruction)
    XCTAssertEqual(bridgedPI?.nodeType, .processingInstructionNode)

    let bridgedComment = DOM.Node.bridged(nodeType: 8, id: 14)
    XCTAssertTrue(bridgedComment is DOM.Comment)
    XCTAssertEqual(bridgedComment?.nodeType, .commentNode)

    let bridgedDocument = DOM.Node.bridged(nodeType: 9, id: 15)
    XCTAssertTrue(bridgedDocument is DOM.DocumentNode)
    XCTAssertEqual(bridgedDocument?.nodeType, .documentNode)

    let bridgedDocType = DOM.Node.bridged(nodeType: 10, id: 16)
    XCTAssertTrue(bridgedDocType is DOM.DocumentType)
    XCTAssertEqual(bridgedDocType?.nodeType, .documentTypeNode)

    let bridgedFragment = DOM.Node.bridged(nodeType: 11, id: 17)
    XCTAssertTrue(bridgedFragment is DOM.DocumentFragment)
    XCTAssertEqual(bridgedFragment?.nodeType, .documentFragmentNode)
  }

  // MARK: - Transparent DocumentFragment packed & whitespace-preserving context

  func testDocumentFragmentTransparentlyPropagatesPackedContextWithoutBreakingBlockSpacing() {
    let preWithFragment = pre {
      DOM.DocumentFragment([DOM.Text("12"), DOM.Text("34")])
    }
    XCTAssertEqual(preWithFragment.render(), "<pre>1234</pre>")

    let preWithLeadingNewlineFragment = pre {
      DOM.DocumentFragment([DOM.Text("\n12"), DOM.Text("34")])
    }
    XCTAssertEqual(preWithLeadingNewlineFragment.render(), "<pre>\n\n1234</pre>")

    let preWithNestedBlock = pre {
      DOM.DocumentFragment([
        div {
          span("a")
          span("b")
        }
      ])
    }
    XCTAssertEqual(preWithNestedBlock.render(), "<pre><div><span>a</span><span>b</span></div></pre>")

    let spanWithFragment = span {
      DOM.DocumentFragment([DOM.Text("12"), DOM.Text("34")])
    }
    XCTAssertEqual(spanWithFragment.render(), "<span>1234</span>")

    // Non-packed container keeps phrasing sibling spacing through a transparent fragment.
    let spacedDiv = div {
      span("a")
      DOM.DocumentFragment([span("b"), span("c")])
    }
    XCTAssertEqual(spacedDiv.render(), "<div><span>a</span> <span>b</span> <span>c</span></div>")

    // Text-bearing outer block does not strip phrasing spacing inside a nested non-pre block.
    let nestedBlockInsideTextDiv = div {
      "Label:"
      DOM.DocumentFragment([
        div {
          span("a")
          span("b")
        }
      ])
    }
    XCTAssertEqual(
      nestedBlockInsideTextDiv.render(),
      "<div>Label:<div><span>a</span> <span>b</span></div></div>"
    )

    let previousPretty = DOM.prettyHTML
    DOM.prettyHTML = true
    defer { DOM.prettyHTML = previousPretty }
    XCTAssertEqual(preWithFragment.render(), "<pre>1234</pre>")
    XCTAssertEqual(preWithNestedBlock.render(), "<pre><div><span>a</span><span>b</span></div></pre>")
  }

  // MARK: - xml:space="preserve" and compact SVG/XML text serialization

  func testSVGAndXMLSerializationPreservesWhitespaceSensitiveTextContainers() throws {
    let svgWithPreserve = try svg {
      text {
        tspan("1")
        tspan("2")
      }.xmlSpace("preserve")
    }.asXMLDocument().render()

    XCTAssertTrue(
      svgWithPreserve.contains("<text xml:space=\"preserve\"><tspan>1</tspan><tspan>2</tspan></text>"),
      "Unexpected SVG output: \(svgWithPreserve)"
    )

    // Even without xml:space, SVG <text> containing only <tspan> children must stay compact.
    let svgNestedText = try svg {
      g {
        text {
          tspan("1")
          tspan("2")
        }
      }
    }.asXMLDocument().render()

    XCTAssertTrue(
      svgNestedText.contains("<text><tspan>1</tspan><tspan>2</tspan></text>"),
      "Unexpected nested SVG output: \(svgNestedText)"
    )
    XCTAssertTrue(svgNestedText.contains("  <g>\n    <text><tspan>1</tspan><tspan>2</tspan></text>\n  </g>"))

    // Inherited xml:space="preserve" on a generic XML ancestor keeps all descendants compact.
    let a = XML.Element(name: "a", text: "1")
    let b = XML.Element(name: "b", text: "2")
    let inner = XML.Element(name: "inner")
    inner.children = [a, b]
    let preserved = XML.Element(name: "wrapper", attributes: [("xml:space", "preserve")])
    preserved.children = [inner]
    XCTAssertEqual(
      preserved.render(),
      "<wrapper xml:space=\"preserve\"><inner><a>1</a><b>2</b></inner></wrapper>"
    )

    // Non-preserved, non-SVG-text containers retain normal block indentation.
    let root = XML.Element(name: "root")
    root.children = [XML.Element(name: "item", text: "ok")]
    XCTAssertEqual(root.render(), "<root>\n  <item>ok</item>\n</root>")
  }

  // MARK: - Presence-based HTML boolean attributes vs textual booleans

  func testHTMLBooleanModifiersRemoveAttributeWhenSwitchedOff() {
    XCTAssertEqual(input().disabled(true).disabled(false).render(), "<input/>")
    XCTAssertEqual(input().required(true).required(false).render(), "<input/>")
    XCTAssertEqual(input().checked(true).checked(false).render(), "<input/>")
    XCTAssertEqual(input().readonly(true).readonly(false).render(), "<input/>")
    XCTAssertEqual(input().autofocus(true).autofocus(false).render(), "<input/>")

    XCTAssertEqual(div().hidden(true).hidden(false).render(), "<div></div>")
    XCTAssertEqual(details().open(true).open(false).render(), "<details></details>")
    XCTAssertEqual(dialog().open(true).open(false).render(), "<dialog></dialog>")
    XCTAssertEqual(form().novalidate(true).novalidate(false).render(), "<form></form>")
    XCTAssertEqual(
      audio().autoplay(true).autoplay(false).loop(true).loop(false).muted(true).muted(false)
        .controls(true).controls(false).render(),
      "<audio></audio>"
    )
    XCTAssertEqual(option("x").selected(true).selected(false).render(), "<option>x</option>")
    XCTAssertEqual(
      script().async(true).async(false).defer(true).defer(false).nomodule(true).nomodule(false).render(),
      "<script></script>"
    )
    XCTAssertEqual(
      select().autofocus(true).autofocus(false).multiple(true).multiple(false).required(true)
        .required(false).render(),
      "<select></select>"
    )
    XCTAssertEqual(
      textarea().autofocus(true).autofocus(false).readonly(true).readonly(false).required(true)
        .required(false).render(),
      "<textarea></textarea>"
    )
    XCTAssertEqual(video().playsinline(true).playsinline(false).render(), "<video></video>")

    // Generic setAttribute(name, Bool) removes HTML boolean attrs on false and keeps true/false for ARIA/data/textual attrs.
    XCTAssertEqual(input().setAttribute("disabled", false).render(), "<input/>")
    XCTAssertEqual(input().setAttribute("disabled", true).setAttribute("disabled", false).render(), "<input/>")
    XCTAssertEqual(input().setAttribute("disabled", true).render(), "<input disabled=\"disabled\"/>")

    XCTAssertEqual(div().ariaHidden(false).render(), "<div aria-hidden=\"false\"></div>")
    XCTAssertEqual(div().setAttribute("aria-hidden", false).render(), "<div aria-hidden=\"false\"></div>")
    XCTAssertEqual(div().setAttribute("data-open", false).render(), "<div data-open=\"false\"></div>")
    XCTAssertEqual(div().draggable(false).render(), "<div draggable=\"false\"></div>")
    XCTAssertEqual(div().setAttribute("draggable", false).render(), "<div draggable=\"false\"></div>")
    XCTAssertEqual(div().spellcheck(false).render(), "<div spellcheck=\"false\"></div>")
    XCTAssertEqual(div().setAttribute("spellcheck", false).render(), "<div spellcheck=\"false\"></div>")

    // Removing JSON script type restores raw JS escaping.
    let revertedScript = script(#"const s = "<!--";"#)
      .type("application/json")
      .removingAttribute("type")
      .render()
    XCTAssertEqual(revertedScript, #"<script>const s = "<\!--";</script>"#)
  }

  // MARK: - Valid CSS dimensional numeric overloads vs unitless properties

  func testDimensionalNumericCSSOverloadsEmitPxForNonzeroAndZeroForZero() {
    let twelve = 12
    let zero = 0
    let half = 1.5
    let zeroDouble = 0.0

    XCTAssertEqual(width(twelve).value, "12px")
    XCTAssertEqual(width(zero).value, "0")
    XCTAssertEqual(width(half).value, "1.5px")
    XCTAssertEqual(width(zeroDouble).value, "0")

    XCTAssertEqual(height(twelve).value, "12px")
    XCTAssertEqual(height(zero).value, "0")
    XCTAssertEqual(padding(twelve).value, "12px")
    XCTAssertEqual(padding(zero).value, "0")
    XCTAssertEqual(padding(zero, px(8)).value, "0 8px")
    XCTAssertEqual(padding(twelve, px(8)).value, "12px 8px")
    XCTAssertEqual(padding(px(8), twelve).value, "8px 12px")
    XCTAssertEqual(margin(twelve).value, "12px")
    XCTAssertEqual(margin(zero).value, "0")
    XCTAssertEqual(top(twelve).value, "12px")
    XCTAssertEqual(left(half).value, "1.5px")
    XCTAssertEqual(right(zero).value, "0")
    XCTAssertEqual(bottom(-4).value, "-4px")
    XCTAssertEqual(gap(8).value, "8px")
    XCTAssertEqual(gap(zero).value, "0")
    XCTAssertEqual(borderRadius(4).value, "4px")
    XCTAssertEqual(borderWidth(2).value, "2px")
    XCTAssertEqual(borderLeftWidth(1).value, "1px")
    XCTAssertEqual(borderSpacing(6).value, "6px")
    XCTAssertEqual(inset(zero).value, "0")
    XCTAssertEqual(inset(8).value, "8px")
    XCTAssertEqual(minInlineSize(zero).value, "0")
    XCTAssertEqual(minInlineSize(100).value, "100px")
    XCTAssertEqual(inlineSize(240).value, "240px")
    XCTAssertEqual(blockSize(32.5).value, "32.5px")
    XCTAssertEqual(marginBlockStart(16).value, "16px")
    XCTAssertEqual(paddingInlineEnd(12).value, "12px")
    XCTAssertEqual(borderInlineStartWidth(2).value, "2px")
    XCTAssertEqual(borderInlineEndWidth(0).value, "0")
    XCTAssertEqual(flex(1, 1, 0).value, "1 1 0")
    XCTAssertEqual(flex(1, 1, 12).value, "1 1 12px")

    // Truly unitless CSS properties remain strictly unitless.
    let unitlessDouble: Double = 1.5
    let opacityDouble: Double = 0.5
    XCTAssertEqual(lineHeight(unitlessDouble).value, "1.5")
    XCTAssertEqual(lineHeight(2).value, "2")
    XCTAssertEqual(zIndex(10).value, "10")
    let opacityProp: CSS.Property = opacity(opacityDouble)
    XCTAssertEqual(opacityProp.value, "0.5")
    XCTAssertEqual(strokeOpacity(opacityDouble).value, "0.5")
    XCTAssertEqual(stopOpacity(opacityDouble).value, "0.5")
    XCTAssertEqual(strokeMiterlimit(4.0).value, "4")
    XCTAssertEqual(flex(1).value, "1")
    XCTAssertEqual(flexGrow(2).value, "2")
    XCTAssertEqual(flexShrink(0).value, "0")
    XCTAssertEqual(order(3).value, "3")
    XCTAssertEqual(tabSize(4).value, "4")
    XCTAssertEqual(webkitLineClamp(3).value, "3")
    XCTAssertEqual(customProperty("--count", 5).value, "5")
  }

  // MARK: - CSS.KeyframesName serialization parity

  func testKeyframesRuleAndAnimationReferencesSerializeNamesIdentically() {
    let spacedRule = keyframes("fade in") {
      from { opacity(0) }
      to { opacity(1) }
    }
    XCTAssertEqual(spacedRule.name, "fade in")
    XCTAssertEqual(spacedRule.keyframesName.value, "\"fade in\"")
    let originalSpacedCSS = spacedRule.cssText
    XCTAssertTrue(originalSpacedCSS.hasPrefix("@keyframes \"fade in\" {\n"), originalSpacedCSS)

    // Self-assignment and repeated assignment preserve the semantic name and CSS serialization.
    spacedRule.name = spacedRule.name
    spacedRule.name = spacedRule.name
    XCTAssertEqual(spacedRule.name, "fade in")
    XCTAssertEqual(spacedRule.cssText, originalSpacedCSS)

    let quotedRule = keyframes("say \"hi\"") {
      from { opacity(0) }
      to { opacity(1) }
    }
    let originalQuotedCSS = quotedRule.cssText
    XCTAssertEqual(quotedRule.name, "say \"hi\"")
    XCTAssertTrue(originalQuotedCSS.hasPrefix("@keyframes \"say \\\"hi\\\"\" {\n"), originalQuotedCSS)
    quotedRule.name = quotedRule.name
    quotedRule.name = "say \"hi\""
    XCTAssertEqual(quotedRule.name, "say \"hi\"")
    XCTAssertEqual(quotedRule.cssText, originalQuotedCSS)

    for reserved in ["none", "initial", "inherit", "unset", "revert", "revert-layer"] {
      let reservedRule = keyframes(reserved) {
        from { opacity(0) }
        to { opacity(1) }
      }
      let originalReservedCSS = reservedRule.cssText
      XCTAssertEqual(reservedRule.name, reserved)
      XCTAssertTrue(
        originalReservedCSS.hasPrefix("@keyframes \"\(reserved)\" {\n"),
        originalReservedCSS
      )
      reservedRule.name = reservedRule.name
      reservedRule.name = reserved
      XCTAssertEqual(reservedRule.name, reserved)
      XCTAssertEqual(reservedRule.cssText, originalReservedCSS)
    }

    let dynamicName = "fade in"
    let dynamicRule = keyframes(dynamicName) {
      from { opacity(0) }
      to { opacity(1) }
    }
    XCTAssertEqual(dynamicRule.cssText, originalSpacedCSS)

    XCTAssertEqual(animation("fade in", s(1), .ease).value, "1s ease \"fade in\"")
    XCTAssertEqual(animationName("fade in").value, "\"fade in\"")
    XCTAssertEqual(animationName(dynamicName).value, "\"fade in\"")
    XCTAssertEqual(animationName(.name("fade in")).value, "\"fade in\"")
    XCTAssertEqual(animationName(.none).value, "none")
    XCTAssertEqual(animationName("none").value, "\"none\"")
    XCTAssertEqual(webkitAnimation(s(1), .ease, "fade in", .infinite).value, "1s ease \"fade in\" infinite")

    let identRule = keyframes("fade-in") {
      from { opacity(0) }
      to { opacity(1) }
    }
    XCTAssertEqual(identRule.name, "fade-in")
    let originalIdentCSS = identRule.cssText
    XCTAssertTrue(originalIdentCSS.hasPrefix("@keyframes fade-in {\n"), originalIdentCSS)
    identRule.name = identRule.name
    XCTAssertEqual(identRule.name, "fade-in")
    XCTAssertEqual(identRule.cssText, originalIdentCSS)
    XCTAssertEqual(animationName("fade-in").value, "fade-in")
  }

  // MARK: - Source-order-preserving CSS declaration accumulation

  func testCSSBuilderPreservesShorthandLonghandSourceOrderAndImportantPrecedence() {
    let interleavedCSS = CSSBuilder.render {
      selector(".box") {
        marginLeft(px(1))
        margin(0)
        marginLeft(px(3))
      }
    }
    XCTAssertEqual(
      interleavedCSS,
      """
      .box {
        margin-left: 1px;
        margin: 0;
        margin-left: 3px;
      }

      """
    )

    let inlineInterleaved = div()
      .style {
        marginLeft(px(1))
        margin(0)
        marginLeft(px(3))
      }
      .render()
    XCTAssertEqual(
      inlineInterleaved,
      "<div style=\"margin-left: 1px; margin: 0; margin-left: 3px;\"></div>"
    )

    // Important declaration must never be clobbered by a trailing ordinary declaration.
    let importantRule = selector(".alert") {
      color(.red).important()
      color(.blue)
    }
    XCTAssertEqual(importantRule.style.cssText, "color: red !important; color: blue;")
    XCTAssertEqual(importantRule.style.getPropertyValue("color"), "red")
    XCTAssertEqual(importantRule.style.getPropertyPriority("color"), "important")

    // Last !important wins when multiple !important declarations exist.
    let doubleImportant = selector(".alert") {
      color(.red).important()
      color(.blue).important()
      color("green")
    }
    XCTAssertEqual(doubleImportant.style.getPropertyValue("color"), "blue")
    XCTAssertEqual(doubleImportant.style.getPropertyPriority("color"), "important")

    // removeProperty clears all duplicates and returns the prior winning value.
    let removed = doubleImportant.style.removeProperty("color")
    XCTAssertEqual(removed, "blue")
    XCTAssertEqual(doubleImportant.style.getPropertyValue("color"), "")
    XCTAssertEqual(doubleImportant.style.length, 0)

    // CSSOM setProperty removes earlier occurrences and appends at the end so mutation wins over shorthands.
    let decl = CSSOM.CSSStyleDeclaration()
    decl.appendProperty("margin-left", "1px")
    decl.appendProperty("margin", "0")
    decl.setProperty("margin-left", "3px")
    XCTAssertEqual(decl.cssText, "margin: 0; margin-left: 3px;")
    XCTAssertEqual(decl.getPropertyValue("margin-left"), "3px")
  }
}
