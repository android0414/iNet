import Testing
@testable import PacketLensCore

@Suite("JSON code editor support")
struct JSONCodeSupportTests {
    @Test func analyzerFoldsFromThirdNestingLevelByDefault() throws {
        let json = """
        {
          "config": {
            "paging": {
              "threshold": 10
            }
          },
          "items": [
            {
              "id": 1,
              "meta": {
                "flag": true
              }
            }
          ]
        }
        """
        let lines = json.components(separatedBy: "\n")
        let analysis = JSONCodeAnalyzer.analyze(lines: lines)

        #expect(analysis.foldEnds[0] == 14)
        #expect(analysis.foldEnds[1] == 5)
        #expect(analysis.foldEnds[2] == 4)
        #expect(analysis.foldEnds[6] == 13)
        #expect(analysis.foldEnds[7] == 12)
        #expect(analysis.foldEnds[9] == 11)

        #expect(analysis.foldLevelsByStart[0] == 1)
        #expect(analysis.foldLevelsByStart[1] == 2)
        #expect(analysis.foldLevelsByStart[2] == 3)
        #expect(analysis.foldLevelsByStart[7] == 3)
        #expect(analysis.foldLevelsByStart[9] == 4)

        #expect(analysis.defaultCollapsedStarts(minimumLevel: 3) == [2, 7, 9])
        #expect(analysis.ancestorFolds(forLine: 10) == [0, 6, 7, 9])
        #expect(analysis.foldRanges.first { $0.startLine == 6 }?.hiddenLineCount == 7)
    }

    @Test func analyzerIgnoresBracketsInsideStringsAndEscapedQuotes() {
        let json = #"""
        {
          "text": "{ [ \"quoted\" ] }",
          "nested": {
            "value": 1
          }
        }
        """#
        let lines = json.components(separatedBy: "\n")
        let analysis = JSONCodeAnalyzer.analyze(lines: lines)

        #expect(analysis.foldEnds[1] == nil)
        #expect(analysis.foldEnds[0] == 5)
        #expect(analysis.foldEnds[2] == 4)
        #expect(analysis.defaultCollapsedStarts(minimumLevel: 3).isEmpty)
    }

    @Test func searchFindsEveryMatchCaseInsensitivelyAndWraps() {
        let lines = [
            "{",
            "  \"foo\": \"Bar foo\"",
            "}"
        ]
        let matches = JSONCodeSearch.matches(query: "FOO", lines: lines)

        #expect(matches.count == 2)
        #expect(matches[0].lineIndex == 1)
        #expect(matches[0].range == NSRange(location: 3, length: 3))
        #expect(matches[1].lineIndex == 1)
        #expect(matches[1].range == NSRange(location: 14, length: 3))

        #expect(JSONCodeSearch.matches(query: "  ", lines: lines).isEmpty)
        #expect(JSONCodeSearch.matches(query: "missing", lines: lines).isEmpty)
        #expect(JSONCodeSearch.nextIndex(current: 2, count: 3, offset: 1) == 0)
        #expect(JSONCodeSearch.nextIndex(current: 0, count: 3, offset: -1) == 2)
        #expect(JSONCodeSearch.nextIndex(current: 0, count: 0, offset: 1) == nil)
    }

    @Test func formatterPreservesKeyOrderAndURISlashes() throws {
        let compact = #"{"b":[1,2],"url":"https://api.example.com/v1/items","a":{"z":true}}"#
        let formatted = try #require(JSONCodeFormatter.prettyPrintedIfValid(compact))

        #expect(formatted.contains("\n"))
        #expect(formatted.contains("https://api.example.com/v1/items"))
        #expect(!formatted.contains("https:\\/\\/"))
        let aIndex = try #require(formatted.range(of: "\"a\""))
        let bIndex = try #require(formatted.range(of: "\"b\""))
        let urlIndex = try #require(formatted.range(of: "\"url\""))
        // 保持作者书写顺序：b → url → a
        #expect(bIndex.lowerBound < urlIndex.lowerBound)
        #expect(urlIndex.lowerBound < aIndex.lowerBound)

        #expect(JSONCodeFormatter.prettyPrintedIfValid("not json") == nil)
        #expect(JSONCodeFormatter.prettyPrintedIfValid("{\"broken\":}") == nil)
    }

    @Test func compactPreviewKeepsStringWhitespaceAndTruncatesWithEllipsis() {
        let lines = [
            "    {",
            "      \"category\": \"catalog\",",
            "      \"data\": {",
            "        \"id\": 1",
            "      }",
            "    }"
        ]
        let preview = JSONCodePreview.compact(
            lines: lines,
            startLine: 0,
            endLine: 5,
            maxCharacters: 80
        )
        #expect(preview.hasPrefix("{\"category\": \"catalog\", \"data\": {"))
        #expect(preview.hasSuffix("…"))

        let spacedString = JSONCodePreview.compact(
            lines: ["  \"msg\": \"hello   world\""],
            startLine: 0,
            endLine: 0,
            maxCharacters: 80
        )
        #expect(spacedString == "\"msg\": \"hello   world\"…")

        let truncated = JSONCodePreview.compact(
            lines: lines,
            startLine: 0,
            endLine: 5,
            maxCharacters: 16
        )
        #expect(truncated.hasSuffix("…"))
        #expect(truncated.count <= 17)
    }

    @Test func pathAnalyzerMapsLinesToJSONPaths() {
        let json = """
        {
          "items": [
            {
              "id": 1,
              "tags": ["a", "b"]
            },
            {
              "id": 2
            }
          ],
          "user": {
            "name": "demo"
          }
        }
        """
        let paths = JSONCodePathAnalyzer.paths(lines: json.components(separatedBy: "\n"))
        #expect(paths[0] == "$")
        #expect(paths[1] == "$.items")
        #expect(paths[2] == "$.items[0]")
        #expect(paths[3] == "$.items[0].id")
        #expect(paths[4] == "$.items[0].tags")
        #expect(paths[5] == "$.items[0]")
        #expect(paths[6] == "$.items[1]")
        #expect(paths[7] == "$.items[1].id")
        #expect(paths[8] == "$.items[1]")
        #expect(paths[9] == "$.items")
        #expect(paths[10] == "$.user")
        #expect(paths[11] == "$.user.name")
        #expect(paths[12] == "$.user")
        #expect(paths[13] == "$")
    }

    @Test func pathAnalyzerHandlesInlineObjectsAndSpecialKeys() {
        let json = """
        {
          "card-list": [
            {"style": {"flowType": "flow"}, "a.b": 1}
          ]
        }
        """
        let paths = JSONCodePathAnalyzer.paths(lines: json.components(separatedBy: "\n"))
        #expect(paths[1] == "$.card-list")
        #expect(paths[2] == "$.card-list[0]")
        #expect(paths[3] == "$.card-list")
        #expect(paths[4] == "$")
    }

    @Test func selectionExpanderReturnsFullSubtreeForCollapsedRows() {
        let fullLines = [
            "{",
            "  \"items\": [",
            "    {",
            "      \"id\": 1",
            "    },",
            "    {",
            "      \"id\": 2",
            "    }",
            "  ],",
            "  \"total\": 2",
            "}"
        ]
        let visibleIDs = [0, 1, 2, 8, 9, 10]
        let preview = "    {\"id\": 1}, {\"id\": 2}…"
        var offsets: [Int] = []
        var lengths: [Int] = []
        var displayed = ""
        for id in visibleIDs {
            if !displayed.isEmpty { displayed += "\n" }
            offsets.append((displayed as NSString).length)
            let text = id == 2 ? preview : fullLines[id]
            lengths.append((text as NSString).length)
            displayed += text
        }

        let start = offsets[1] + 2
        let end = offsets[4] + 5
        let expanded = JSONCodeSelectionExpander.expandedText(
            visibleLineIDs: visibleIDs,
            visibleLineLengths: lengths,
            lineStartOffsets: offsets,
            collapsedLineIDs: [2],
            foldEnds: [2: 7],
            fullLines: fullLines,
            selection: NSRange(location: start, length: end - start)
        )

        let expected = [
            "\"items\": [",
            fullLines[2...7].joined(separator: "\n"),
            fullLines[8],
            "  \"to"
        ].joined(separator: "\n")
        #expect(expanded == expected)
        #expect(!expanded.contains("…"))
    }

    @Test func selectionExpanderReplacesPartiallySelectedCollapsedRowWithSubtree() {
        let fullLines = [
            "{",
            "  \"card\": {",
            "    \"id\": 1",
            "  }",
            "}"
        ]
        let visibleIDs = [0, 1, 3, 4]
        let preview = "  \"card\": {id: 1}…"
        var offsets: [Int] = []
        var lengths: [Int] = []
        var displayed = ""
        for id in visibleIDs {
            if !displayed.isEmpty { displayed += "\n" }
            offsets.append((displayed as NSString).length)
            let text = id == 1 ? preview : fullLines[id]
            lengths.append((text as NSString).length)
            displayed += text
        }

        let start = offsets[1] + 4
        let expanded = JSONCodeSelectionExpander.expandedText(
            visibleLineIDs: visibleIDs,
            visibleLineLengths: lengths,
            lineStartOffsets: offsets,
            collapsedLineIDs: [1],
            foldEnds: [1: 3],
            fullLines: fullLines,
            selection: NSRange(location: start, length: 5)
        )

        #expect(expanded == fullLines[1...3].joined(separator: "\n"))
    }

    @Test func selectionExpanderKeepsExpandedSelectionsUnchanged() {
        let fullLines = [
            "{",
            "  \"a\": 1",
            "}"
        ]
        let visibleIDs = [0, 1, 2]
        let offsets: [Int] = [0, 2, 11]
        let lengths: [Int] = fullLines.map { ($0 as NSString).length }
        let displayed = fullLines.joined(separator: "\n")
        let selection = NSRange(location: 0, length: (displayed as NSString).length)

        let expanded = JSONCodeSelectionExpander.expandedText(
            visibleLineIDs: visibleIDs,
            visibleLineLengths: lengths,
            lineStartOffsets: offsets,
            collapsedLineIDs: [],
            foldEnds: [0: 2, 1: 1],
            fullLines: fullLines,
            selection: selection
        )

        #expect(expanded == displayed)
    }
}

@Suite("JSON default folding")
struct JSONDefaultFoldTests {
    @Test func zeroLevelMeansFullyExpanded() {
        let multi = """
        {
          "config": {
            "paging": {
              "threshold": 10
            }
          }
        }
        """
        let analysis = JSONCodeAnalyzer.analyze(lines: multi.components(separatedBy: "\n"))
        #expect(analysis.defaultCollapsedStarts(minimumLevel: 0).isEmpty)
        #expect(analysis.defaultCollapsedStarts(minimumLevel: -1).isEmpty)
        #expect(!analysis.defaultCollapsedStarts(minimumLevel: 3).isEmpty)
    }
}

@Suite("JSON validation and punctuation normalization")
struct JSONValidationTests {
    @Test func validatesAndFormatsJSON() throws {
        let result = JSONCodeFormatter.validate(#"{"b":2,"a":1}"#)
        let formatted = try result.get()
        #expect(formatted.contains("\n"))
        // 保持原有字段顺序，不按字母重排
        #expect(formatted.range(of: "\"b\"")!.lowerBound < formatted.range(of: "\"a\"")!.lowerBound)
        #expect(JSONCodeFormatter.prettyPrintedIfValid(#"{"a":1}"#) != nil)
    }

    @Test func formatterPreservesUnicodeStringsAndEmptyContainers() throws {
        let source = #"{"title":"中文，引号“x”","empty":{},"list":[]}"#
        let formatted = try #require(JSONCodeFormatter.prettyPrintedIfValid(source))
        #expect(formatted.contains("中文，引号“x”"))
        #expect(formatted.contains("\"empty\" : {}"))
        #expect(formatted.contains("\"list\" : []"))
    }

    @Test func reportsJSONValidationErrorsWithLocation() {
        let invalid = "{\n  \"a\": 1,\n  \"b\": }\n}"
        guard case .failure(let error) = JSONCodeFormatter.validate(invalid) else {
            Issue.record("Expected validation failure")
            return
        }
        #expect(error.line == 3)
        #expect(error.column != nil)
        #expect(!error.description.isEmpty)
    }

    @Test func rejectsEmptyOrNonJSONText() {
        #expect(JSONCodeFormatter.validationError(for: "  ") != nil)
        #expect(JSONCodeFormatter.validationError(for: "plain text") != nil)
        #expect(JSONCodeFormatter.prettyPrintedIfValid("plain text") == nil)
    }

    @Test func normalizesChineseFullWidthPunctuation() {
        let input = "｛“key”：［１，２］｝"
        let normalized = FullWidthPunctuationNormalizer.normalize(input)
        #expect(normalized.contains("{"))
        #expect(normalized.contains("\"key\""))
        #expect(normalized.contains(":"))
        #expect(normalized.contains(","))
        #expect(FullWidthPunctuationNormalizer.containsFullWidthPunctuation(input))
        #expect(!FullWidthPunctuationNormalizer.containsFullWidthPunctuation(normalized))
        #expect(FullWidthPunctuationNormalizer.normalize(#"{"a": 1}"#) == #"{"a": 1}"#)
    }

    @Test func normalizesASCIISymbolsFromMixedPunctuation() {
        let input = "｛\n  “name”： ‘value’，\n  ［１］： true\n｝"
        let normalized = FullWidthPunctuationNormalizer.normalize(input)
        #expect(normalized == "{\n  \"name\": 'value',\n  [１]: true\n}")
    }

    @Test func streamingSearchDeliversChunks() {
        let lines = (0..<1200).map { index in index == 700 ? "  \"needle\": true" : "  \"value\": \(index)" }
        var delivered: [JSONCodeSearchMatch] = []
        JSONCodeSearch.scan(query: "needle", lines: lines) { delivered.append(contentsOf: $0) }
        #expect(delivered.count == 1)
        #expect(delivered.first?.lineIndex == 700)
    }

    @Test func autoPairsBracesBracketsAndQuotes() {
        #expect(JSONAutoPairer.action(forTyped: "{", in: "", selectedRange: NSRange(location: 0, length: 0))
            == .insert(replacement: "{}", selectionAfter: NSRange(location: 1, length: 0)))
        #expect(JSONAutoPairer.action(forTyped: "[", in: "", selectedRange: NSRange(location: 0, length: 0))
            == .insert(replacement: "[]", selectionAfter: NSRange(location: 1, length: 0)))
        #expect(JSONAutoPairer.action(forTyped: "\"", in: "", selectedRange: NSRange(location: 0, length: 0))
            == .insert(replacement: "\"\"", selectionAfter: NSRange(location: 1, length: 0)))
    }

    @Test func autoPairsWrapExistingSelection() {
        let action = JSONAutoPairer.action(
            forTyped: "{",
            in: "key",
            selectedRange: NSRange(location: 0, length: 3)
        )
        #expect(action == .insert(replacement: "{key}", selectionAfter: NSRange(location: 1, length: 3)))
    }

    @Test func typingCloserSkipsExistingCloser() {
        #expect(JSONAutoPairer.action(forTyped: "}", in: "{}", selectedRange: NSRange(location: 1, length: 0))
            == .moveCaret(2))
        #expect(JSONAutoPairer.action(forTyped: "]", in: "[]", selectedRange: NSRange(location: 1, length: 0))
            == .moveCaret(2))
        let quote = JSONAutoPairer.action(forTyped: "\"", in: "\"\"", selectedRange: NSRange(location: 1, length: 0))
        #expect(quote == .moveCaret(2))
    }

    @Test func backspaceRemovesEmptyPairs() {
        #expect(JSONAutoPairer.backspaceDeletionRange(in: "{}", selectedRange: NSRange(location: 1, length: 0))
            == NSRange(location: 0, length: 2))
        #expect(JSONAutoPairer.backspaceDeletionRange(in: "[]", selectedRange: NSRange(location: 1, length: 0))
            == NSRange(location: 0, length: 2))
        #expect(JSONAutoPairer.backspaceDeletionRange(in: "\"\"", selectedRange: NSRange(location: 1, length: 0))
            == NSRange(location: 0, length: 2))
        #expect(JSONAutoPairer.backspaceDeletionRange(in: "{}x", selectedRange: NSRange(location: 1, length: 0))
            == NSRange(location: 0, length: 2))
        #expect(JSONAutoPairer.backspaceDeletionRange(in: "{}", selectedRange: NSRange(location: 2, length: 0)) == nil)
    }

    @Test func autoPairDoesNotDuplicateQuotesInsideString() {
        #expect(JSONAutoPairer.action(forTyped: "\"", in: "\"abc", selectedRange: NSRange(location: 4, length: 0)) == nil)
        #expect(JSONAutoPairer.action(forTyped: "{", in: "\"abc", selectedRange: NSRange(location: 4, length: 0))
            == .insert(replacement: "{}", selectionAfter: NSRange(location: 5, length: 0)))
    }

    @Test func autoIndentAlignsChildrenAfterOpenBraceAndBracket() {
        let object = "{\n  \"config\": {"
        let objectRange = NSRange(location: (object as NSString).length, length: 0)
        let objectResult = JSONAutoIndenter.newline(in: object, selectedRange: objectRange)
        #expect(objectResult?.replacement == "\n    ")
        #expect(objectResult?.selectionOffsetInReplacement == 5)

        let array = "{\n  \"items\": ["
        let arrayRange = NSRange(location: (array as NSString).length, length: 0)
        let arrayResult = JSONAutoIndenter.newline(in: array, selectedRange: arrayRange)
        #expect(arrayResult?.replacement == "\n    ")
    }

    @Test func autoIndentSplitsEmptyContainerIntoBlock() {
        let document = "{\n  \"config\": {}"
        let location = (document as NSString).range(of: "{}").location + 1
        let result = JSONAutoIndenter.newline(
            in: document,
            selectedRange: NSRange(location: location, length: 0)
        )
        #expect(result?.replacement == "\n    \n  ")
        #expect(result?.selectionOffsetInReplacement == 5)
    }

    @Test func autoIndentKeepsLineIndentWhenNotOpeningBlock() {
        let document = "{\n  \"items\": [\n    \"a\""
        let location = (document as NSString).length
        let result = JSONAutoIndenter.newline(
            in: document,
            selectedRange: NSRange(location: location, length: 0)
        )
        #expect(result?.replacement == "\n    ")
    }

    @Test func returnKeyDoesNotIncreaseIndentInsideString() {
        let document = "{\n  \"text\": \"hello"
        let location = (document as NSString).length
        let result = JSONAutoIndenter.newline(
            in: document,
            selectedRange: NSRange(location: location, length: 0)
        )
        #expect(result?.replacement == "\n  ")
    }
}
