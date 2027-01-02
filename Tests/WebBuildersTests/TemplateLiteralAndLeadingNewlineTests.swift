import HTMLBuilder
import JSBuilder
import WebTypes
import XCTest

@testable import DOMBuilder

final class TemplateLiteralAndLeadingNewlineTests: XCTestCase {

  // MARK: - Raw <script> lexical-context-aware escaping

  func testScriptElementPreservesComparisonBeforeRegexWhileEscapingStringsAndComments() {
    let regexComparison = script(#"console.log(0</script/.test("script"))"#).render()
    XCTAssertEqual(regexComparison, #"<script>console.log(0< /script/.test("script"))</script>"#)

    let mixed = script(#"const s = "</script>"; const ok = 0</script/.test("script"); // <!--"#).render()
    XCTAssertEqual(
      mixed,
      #"<script>const s = "<\/script>"; const ok = 0< /script/.test("script"); // <\!--</script>"#
    )

    // Longer tag-like prefixes without a valid HTML script end-tag delimiter remain untouched.
    let rawScripture = script(#"const s = String.raw`</scripture>`; const u = String.raw`</SCRIPTED>`;"#).render()
    XCTAssertEqual(
      rawScripture,
      #"<script>const s = String.raw`</scripture>`; const u = String.raw`</SCRIPTED>`;</script>"#
    )
    XCTAssertEqual(
      script(#"const a = "</script_extra>"; const b = "</script]";"#).render(),
      #"<script>const a = "</script_extra>"; const b = "</script]";</script>"#
    )

    // All valid HTML script end-tag delimiters (>, /, space, tab, LF, CR, FF) are neutralized.
    for delim in [">", "/", " ", "\t", "\n", "\r", "\u{0C}"] {
      let rendered = script("const s = `</ScRiPt\(delim)x`;").render()
      XCTAssertEqual(rendered, "<script>const s = `<\\/ScRiPt\(delim)x`;</script>")
    }
  }

  // MARK: - JSExpression.templateLiteral placeholder resolution across `$`

  func testTemplateLiteralSubstitutesPlaceholderImmediatelyFollowingDollarSign() {
    let cost = JSExpression.templateLiteral("Cost: ${price}", [("{price}", .number(12))]).render(indent: 0)
    XCTAssertEqual(cost, "`Cost: $${12}`")

    let doubleDollar = JSExpression.templateLiteral("USD $${amount}", [("{amount}", .identifier("n"))]).render(indent: 0)
    XCTAssertEqual(doubleDollar, "`USD $$${n}`")

    // Placeholder nested inside literal `${...}` still escapes the unmatched `${` prefix.
    let insideLiteralInterp = JSExpression.templateLiteral("a${b}", [("b", .number(1))]).render(indent: 0)
    XCTAssertEqual(insideLiteralInterp, #"`a\${${1}}`"#)

    // Backslash before placeholder escapes only the static backslash.
    let afterBackslash = JSExpression.templateLiteral(#"a\{x}"#, [("{x}", .number(7))]).render(indent: 0)
    XCTAssertEqual(afterBackslash, #"`a\\${7}`"#)

    // Static `${literal}` with no matching placeholder remains escaped.
    let staticOnly = JSExpression.templateLiteral("Cost: ${literal}", [("{other}", .number(1))]).render(indent: 0)
    XCTAssertEqual(staticOnly, #"`Cost: \${literal}`"#)

    // Longest-match placeholder wins when one placeholder prefixes another.
    let longestMatch = JSExpression.templateLiteral(
      "${price} / ${price_tax}",
      [("{price}", .number(10)), ("{price_tax}", .number(12))]
    ).render(indent: 0)
    XCTAssertEqual(longestMatch, "`$${10} / $${12}`")

    // Standard `${name}` placeholder and static escaping of backticks, angle brackets, CR, NUL.
    let standard = JSExpression.templateLiteral(
      "`<tag>` ${v}\r\u{00}",
      [("${v}", .string("ok"))]
    ).render(indent: 0)
    XCTAssertEqual(standard, #"`\`\u003ctag\u003e\` ${"ok"}\r\u0000`"#)
  }

  // MARK: - Mixed-case whitespace-preserving HTML tags and effective text inspection

  func testMixedCasePreTextareaAndListingPreserveLeadingNewlines() {
    for tag in ["pre", "PRE", "Pre", "textarea", "TEXTAREA", "TextArea", "listing", "LISTING", "Listing"] {
      let lf = DOM.Element(ns: .html, tag: tag, children: [DOM.Text("\nx")])
      XCTAssertEqual(lf.render(), "<\(tag)>\n\nx</\(tag)>", "LF mismatch for <\(tag)>")

      let crlf = DOM.Element(ns: .html, tag: tag, children: [DOM.Text("\r\nx")])
      XCTAssertEqual(crlf.render(), "<\(tag)>&#13;\nx</\(tag)>", "CRLF mismatch for <\(tag)>")

      let cr = DOM.Element(ns: .html, tag: tag, children: [DOM.Text("\rx")])
      XCTAssertEqual(cr.render(), "<\(tag)>&#13;x</\(tag)>", "CR mismatch for <\(tag)>")

      let noLead = DOM.Element(ns: .html, tag: tag, children: [DOM.Text("x\ny")])
      XCTAssertEqual(noLead.render(), "<\(tag)>x\ny</\(tag)>", "Non-leading mismatch for <\(tag)>")

      let viaFragment = DOM.Element(
        ns: .html,
        tag: tag,
        children: [DOM.DocumentFragment([DOM.Text(""), DOM.Text("\nx")])]
      )
      XCTAssertEqual(viaFragment.render(), "<\(tag)>\n\nx</\(tag)>", "Fragment mismatch for <\(tag)>")
    }

    // Non-HTML namespace elements must not double leading newlines.
    let svgPre = DOM.Element(ns: .svg, tag: "pre", children: [DOM.Text("\nx")])
    XCTAssertEqual(svgPre.render(), "<pre>\nx</pre>")

    // Pretty-printing must not inject indentation inside mixed-case PRE, TEXTAREA, or LISTING.
    let previous = DOM.prettyHTML
    DOM.prettyHTML = true
    defer { DOM.prettyHTML = previous }

    for tag in ["PRE", "LISTING"] {
      let element = DOM.Element(
        ns: .html,
        tag: tag,
        children: [DOM.Element(ns: .html, tag: "span", children: [DOM.Text("a")])],
        inline: false
      )
      XCTAssertEqual(element.render(), "<\(tag)><span>a</span></\(tag)>")
    }
    let textareaPretty = DOM.Element(
      ns: .html,
      tag: "TEXTAREA",
      children: [DOM.Text("a"), DOM.Text("b")],
      inline: false
    )
    XCTAssertEqual(textareaPretty.render(), "<TEXTAREA>ab</TEXTAREA>")
  }

  func testStartsWithNewlineInspectsLiveHydratedTextAndFragmentChildren() {
    // Simulated hydrated browser text node (`id >= 0`, empty stored `content`) whose live value begins with LF.
    let liveNewlineText = DOM.Text(id: 42)
    XCTAssertEqual(liveNewlineText.content, "")
    let liveValues: [Int32: String] = [
      42: "\nlive content",
      43: "\rlive cr",
      44: "",
      45: "plain",
    ]
    let resolveText: (DOM.Text) -> String = { node in
      node.id >= 0 ? (liveValues[node.id] ?? "") : node.content
    }

    XCTAssertTrue(DOM.Element.startsWithNewline([liveNewlineText], textContent: resolveText))
    XCTAssertFalse(DOM.Element.startsWithNewline([DOM.Text(id: 43)], textContent: resolveText))
    XCTAssertFalse(DOM.Element.startsWithNewline([DOM.Text(id: 45)], textContent: resolveText))

    // Empty live text node followed by a live newline text node still detects leading newline.
    XCTAssertTrue(
      DOM.Element.startsWithNewline([DOM.Text(id: 44), DOM.Text(id: 42)], textContent: resolveText)
    )

    // Live hydrated DocumentFragment (`id >= 0`, empty stored `children`) whose live children begin with LF.
    let liveFragment = DOM.DocumentFragment(id: 99)
    XCTAssertTrue(liveFragment.children.isEmpty)
    let liveFragments: [Int32: [DOM.Node]] = [
      99: [DOM.Text(id: 44), DOM.Text(id: 42)],
      100: [DOM.Element(ns: .html, tag: "span"), DOM.Text(id: 42)],
    ]
    let resolveFragment: (DOM.DocumentFragment) -> [DOM.Node] = { frag in
      frag.id >= 0 ? (liveFragments[frag.id] ?? []) : frag.children
    }

    XCTAssertTrue(
      DOM.Element.startsWithNewline(
        [liveFragment],
        textContent: resolveText,
        fragmentChildren: resolveFragment
      )
    )
    XCTAssertFalse(
      DOM.Element.startsWithNewline(
        [DOM.DocumentFragment(id: 100)],
        textContent: resolveText,
        fragmentChildren: resolveFragment
      )
    )
  }
}
