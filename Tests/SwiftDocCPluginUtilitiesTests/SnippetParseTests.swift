// This source file is part of the Swift.org open source project
//
// Copyright (c) 2022 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for Swift project authors

import Foundation
@testable import Snippets
import XCTest

class SnippetParseTests: XCTestCase {
    static let fakeSnippetsDir = URL(fileURLWithPath: "/tmp/MyPackage/Snippets")
    static let fakeSourceFilename = fakeSnippetsDir.appendingPathComponent("Something").appendingPathComponent("Test.swift")
    func testParseEmpty() {
        let source = ""
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)

        XCTAssertEqual(SnippetParseTests.fakeSourceFilename, snippet.sourceFile)
        XCTAssertTrue(snippet.explanation.isEmpty)
        XCTAssertTrue(snippet.presentationLines.isEmpty)
    }

    func testParseFull() {
        let expectedExplanation = "This is a snippet"

        let source = """
        // \(expectedExplanation)

        func shown() {
            print("Hello, world!")
        }

        // snippet.hide
        hidden()

        // snippet.show
        shown()
        """

        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)

        let expectedCode = """
        func shown() {
            print("Hello, world!")
        }

        shown()
        """

        XCTAssertEqual(SnippetParseTests.fakeSourceFilename, snippet.sourceFile)
        XCTAssertEqual(expectedExplanation, snippet.explanation)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    /// Using a hide marker inside a hidden region has no effect except that the redundant hide markers are still not included.
    func testParseRedundantMarkers() {
        let source = """
        // This is a snippet
        // snippet.show
        func shown() {
            print("Hello, world!")
        }

        // snippet.hide
        hidden()

        // snippet.hide
        // snippet.show
        shown()
        """

        let expectedCode = """
        func shown() {
            print("Hello, world!")
        }

        shown()
        """

        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)

        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    /// Empty or whitespace-only leading and trailing lines are removed from both the explanation and presentation code.
    func testParseRemoveLeadingAndTrailingNewlines() {
        let source = """

        //
        // This is a snippet.
        //


        func foo()



        """
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual("This is a snippet.", snippet.explanation)
        XCTAssertEqual("func foo()", snippet.presentationCode)
    }

    /// The parser removes some equal amount of indentation from the final presentation code lines
    /// enough to ensure that at least one line has no indentation. This ensures that the code isn't needlessly indented.
    func testParseRemoveMinimumIndentation() {
        do {
            let source = """
            // snippet.hide
            struct MyStruct {
                // snippet.show
                func foo()
            // snippet.hide
            }
            """
            let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
            XCTAssertEqual("func foo()", snippet.presentationCode)
        }
        
        do {
            let source = """
            // snippet.hide
            struct Outer {
                // snippet.show
                struct Inner {
                    func foo()
                }
            // snippet.hide
            }
            """

            let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)

            XCTAssertEqual("""
            struct Inner {
                func foo()
            }
            """, snippet.presentationCode)
        }
    }

    /// Although snippet markers use the same comment `"//"` prefix as the explanation, the parser should
    /// stop collecting explanation heading lines when encountering a snippet marker.
    func testExplanationInterruptedByVisibilityMark() {
        let source = """
        // This is
        // the explanation.
        // snippet.hide
        import Foo
        // snippet.show
        // Just a regular comment.
        Foo.foo()
        """
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual("This is\nthe explanation.", snippet.explanation)
        XCTAssertEqual("""
        // Just a regular comment.
        Foo.foo()
        """, snippet.presentationCode)
    }

    /// Only trimming initial indentation measured from the first line: this is
    /// behavior common to Swift documentation comments.
    /// Indentation measuring point in the `source` below:
    ///    *
    func testExplanationRemoveMinimumIndentation() {
        let source = """
        //    An explanation\u{0020}\u{0020}
        //    with high indentation
        //        is trimmed
        //       just enough
        // but not too much.
        foo()
        """

        // \u{0020}\u{0020} here is a hard line break in Markdown: included here to ensure it's preserved.

        // "but not too much" shouldn't be trimmed just because the measurement point was beyond it:
        // this is behavior common to Swift documentation comments.
        let expectedExplanation = """
        An explanation\u{0020}\u{0020}
        with high indentation
            is trimmed
           just enough
        but not too much.
        """

        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedExplanation, snippet.explanation)
    }

    /// A blank line will terminate the explanation heading.
    func testExplanationInterruptedByNonCommentLine() {
        let sources = [
            """
            // This is
            // the explanation
            thisIsNot()
            """,

            """
            // This is
            // the explanation

            // this is not
            thisIsNot()
            """,
        ]
        for source in sources {
            let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
            XCTAssertEqual("This is\nthe explanation", snippet.explanation)
        }
    }
    
    // MARK: Slice Tests
    
    func testSliceBasic() {
        let expectedExplanation = "This is the explanation"
        let source = """
        // \(expectedExplanation)
        
        // snippet.foo
        func foo()
        // snippet.end
        """
        
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedExplanation, snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["foo"], "func foo()")
        XCTAssertEqual("func foo()", snippet.presentationCode)
    }
    
    func testSliceMultiple() {
        let source = """
        // snippet.foo
        func foo() {}
        // snippet.end
        
        other()
        
        // snippet.bar
        func bar() {}
        // snippet.end
        
        other()
        """
        
        let expectedPresentationCode = """
        func foo() {}
        
        other()
        
        func bar() {}
        
        other()
        """
        
        let expectedSlices = [
            "foo": "func foo() {}",
            "bar": "func bar() {}",
        ]
        
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        for (identifier, code) in expectedSlices {
            XCTAssertEqual(snippet[identifier], code)
        }
    }
    
    /// Starting a new slice ends the previous slice before starting another. Slices do not overlap.
    func testSliceEndsPreviousSlice() {
        let source = """
        // snippet.foo
        func foo() {}
        
        // snippet.bar
        func bar() {}
        """
        
        let expectedPresentationCode = """
        func foo() {}
        
        func bar() {}
        """
        
        let expectedSlices = [
            "foo": "func foo() {}",
            "bar": "func bar() {}",
        ]

        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        for (identifier, code) in expectedSlices {
            XCTAssertEqual(snippet[identifier], code)
        }
    }
    
    /// The start and end lines of slices are always non-empty.
    func testSliceOmitsLeadingAndTrailingBlankLines() {
        let source = """
        // This is the explanation.
        
        // snippet.foo
        
        func foo() {}
        
        // snippet.end
        foo()
        """
        
        let expectedPresentationCode = """
        func foo() {}
        
        foo()
        """
        
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        
        XCTAssertEqual(snippet["foo"], "func foo() {}")
    }
    
    /// Slices inside hidden regions are not kept.
    func testSliceInHiddenRegion() {
        let source = """
        // This is the explanation.
        
        // snippet.hide
        
        // snippet.foo
        func foo() {}
        // snippet.end
        
        // snippet.show
        foo()
        """
        
        let expectedPresentationCode = "foo()"
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        XCTAssertTrue(snippet.slices.isEmpty)
    }
    
    /// Slices started inside hidden regions are not kept, even if they end outside them.
    func testSliceStartsInsideHiddenRegionButEndsOutsideIt() {
        let source = """
        // This is the explanation.
        
        // snippet.hide
        
        // snippet.foo
        func foo() {}
        // snippet.show
        foo()
        // snippet.end
        """
        
        let expectedPresentationCode = "foo()"
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        XCTAssertTrue(snippet.slices.isEmpty)
    }
    
    /// Slices can hide regions within them.
    func testSliceContainsHiddenRegion() {
        let source = """
        // This is the explanation.
        
        // snippet.foo
        func foo() {
            let x = 1
            // snippet.hide
            debugPrint(x)
            // snippet.show
        }
        // snippet.end
        foo()
        """
        
        let expectedPresentationCode = """
        func foo() {
            let x = 1
        }
        foo()
        """
        
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["foo"], """
        func foo() {
            let x = 1
        }
        """)
    }
    
    /// If a snippet.end marker is encountered in a hidden region,
    /// still end the slice with whatever non-hidden content it collected before the hidden region started.
    func testSliceEndInsideHiddenRegion() {
        let source = """
        // This is the explanation.
        
        // snippet.foo
        func foo() {
            let x = 1
            // snippet.hide
            debugPrint(x)
        }
        // snippet.end
        // snippet.show
        foo()
        """
        
        let expectedPresentationCode = """
        func foo() {
            let x = 1
        foo()
        """
        
        let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
        XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["foo"], """
        func foo() {
            let x = 1
        """)
    }
    
    /// Empty slices are not kept.
    func testSliceEmpty() {
        do {
            let source = """
            // This is the explanation.
            
            // snippet.foo
            // snippet.end
            
            func foo() {}
            """
            
            let expectedPresentationCode = """
            func foo() {}
            """
            
            let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
            XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
            XCTAssertTrue(snippet.slices.isEmpty)
        }
        
        do {
            let source = """
            // This is the explanation.
            
            // snippet.foo
            // snippet.hide
            func foo() {}
            // snippet.show
            // snippet.end
            func bar() {}
            """

            let expectedPresentationCode = """
            func bar() {}
            """

            let snippet = Snippet(parsing: source, sourceFile: SnippetParseTests.fakeSourceFilename)
            XCTAssertEqual(expectedPresentationCode, snippet.presentationCode)
            XCTAssertTrue(snippet.slices.isEmpty)
        }
    }

    func testParseJavaSnippet() {
        let javaSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("JavaExample.java")

        let source = """
        // A Java example showing basic usage.

        /* snippet.hide */
        import java.util.List;
        // snippet.show

        // snippet.setup
        List<String> items = List.of("a", "b", "c");
        // snippet.end

        for (String item : items) {
            System.out.println(item);
        }
        """

        let snippet = Snippet(parsing: source, sourceFile: javaSourceFile)
        XCTAssertEqual("A Java example showing basic usage.", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["setup"], "List<String> items = List.of(\"a\", \"b\", \"c\");")

        let expectedCode = """
        List<String> items = List.of("a", "b", "c");

        for (String item : items) {
            System.out.println(item);
        }
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testParseCppSnippet() {
        let cppSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.cpp")

        let source = """
        // A C++ snippet

        // snippet.hide
        #include <iostream>
        // snippet.show

        int main() {
            std::cout << "Hello" << std::endl;
            return 0;
        }
        """

        let snippet = Snippet(parsing: source, sourceFile: cppSourceFile)
        XCTAssertEqual("A C++ snippet", snippet.explanation)
        XCTAssertEqual("""
        int main() {
            std::cout << "Hello" << std::endl;
            return 0;
        }
        """, snippet.presentationCode)
    }

    func testParsePythonSnippet() {
        let pythonSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.py")

        let source = """
        # A Python example showing list comprehension

        # snippet.hide
        import sys
        # snippet.show

        # snippet.setup
        numbers = [1, 2, 3, 4, 5]
        # snippet.end

        squares = [x * x for x in numbers]
        print(squares)
        """

        let snippet = Snippet(parsing: source, sourceFile: pythonSourceFile)
        XCTAssertEqual("A Python example showing list comprehension", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["setup"], "numbers = [1, 2, 3, 4, 5]")

        let expectedCode = """
        numbers = [1, 2, 3, 4, 5]

        squares = [x * x for x in numbers]
        print(squares)
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testParseBashSnippet() {
        let bashSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.sh")

        let source = """
        # A bash script example

        # snippet.hide
        set -euo pipefail
        # snippet.show

        echo "Hello, world!"
        """

        let snippet = Snippet(parsing: source, sourceFile: bashSourceFile)
        XCTAssertEqual("A bash script example", snippet.explanation)
        XCTAssertEqual("echo \"Hello, world!\"", snippet.presentationCode)
    }

    func testParseHtmlSnippet() {
        let htmlSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!-- snippet.hide -->
        <!DOCTYPE html>
        <!-- snippet.show -->

        <!-- snippet.body -->
        <div class="container">
            <p>Hello</p>
        </div>
        <!-- snippet.end -->

        <footer>End</footer>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["body"], """
        <div class="container">
            <p>Hello</p>
        </div>
        """)

        let expectedCode = """
        <div class="container">
            <p>Hello</p>
        </div>

        <footer>End</footer>
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testParseYamlSnippet() {
        let yamlSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.yaml")

        let source = """
        # A YAML configuration example

        # snippet.hide
        version: "3"
        # snippet.show

        # snippet.services
        services:
          web:
            image: nginx
            ports:
              - "80:80"
        # snippet.end

        volumes:
          data: {}
        """

        let snippet = Snippet(parsing: source, sourceFile: yamlSourceFile)
        XCTAssertEqual("A YAML configuration example", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["services"], """
        services:
          web:
            image: nginx
            ports:
              - "80:80"
        """)

        let expectedCode = """
        services:
          web:
            image: nginx
            ports:
              - "80:80"

        volumes:
          data: {}
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testParseUnknownLanguageWithSlashSlashComments() {
        let pklSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.pkl")

        // We just assume an unknown language can likely handle # or //
        let source = """
        // A Pkl configuration example

        // snippet.hide
        amends "base.pkl"
        // snippet.show

        # snippet.config
        host = "localhost"
        port = 8080
        # snippet.end

        debug = true
        """

        let snippet = Snippet(parsing: source, sourceFile: pklSourceFile)
        XCTAssertEqual("A Pkl configuration example", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["config"], """
        host = "localhost"
        port = 8080
        """)

        let expectedCode = """
        host = "localhost"
        port = 8080

        debug = true
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testParseUnknownLanguageWithHashComments() {
        let confSourceFile = SnippetParseTests.fakeSnippetsDir
            .appendingPathComponent("Example.conf")

        let source = """
        # A configuration file example

        # snippet.hide
        [defaults]
        # snippet.show

        # snippet.main
        server = 127.0.0.1
        port = 3000
        # snippet.end

        log_level = info
        """

        let snippet = Snippet(parsing: source, sourceFile: confSourceFile)
        XCTAssertEqual("A configuration file example", snippet.explanation)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(snippet["main"], """
        server = 127.0.0.1
        port = 3000
        """)

        let expectedCode = """
        server = 127.0.0.1
        port = 3000

        log_level = info
        """
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }
}

class SnippetParseWarningTests: XCTestCase {
    static let fakeSnippetsDir = URL(fileURLWithPath: "/tmp/MyPackage/Snippets")

    func testWarningOnTrailingContentAfterBlockCommentMarker() {
        let javaSourceFile = SnippetParseWarningTests.fakeSnippetsDir
            .appendingPathComponent("Example.java")

        let source = """
        // An example

        /* snippet.hide */ import java.util.List;
        // snippet.show

        List<String> items = List.of("a", "b");
        """

        let snippet = Snippet(parsing: source, sourceFile: javaSourceFile)
        XCTAssertEqual(1, snippet.warnings.count)
        let warning = snippet.warnings[0]
        XCTAssertEqual("Example.java", warning.file)
        XCTAssertEqual(3, warning.line)
        XCTAssertEqual("import java.util.List;", warning.text)
        XCTAssertTrue(warning.description.contains("Example.java:3:"))
    }

    func testNoWarningOnCleanBlockCommentMarker() {
        let javaSourceFile = SnippetParseWarningTests.fakeSnippetsDir
            .appendingPathComponent("Example.java")

        let source = """
        // An example

        /* snippet.hide */
        import java.util.List;
        // snippet.show

        List<String> items = List.of("a", "b");
        """

        let snippet = Snippet(parsing: source, sourceFile: javaSourceFile)
        XCTAssertTrue(snippet.warnings.isEmpty)
    }

    func testNoWarningOnLineCommentMarkers() {
        let swiftSourceFile = SnippetParseWarningTests.fakeSnippetsDir
            .appendingPathComponent("Example.swift")

        let source = """
        // An example

        // snippet.hide
        import Foundation
        // snippet.show

        print("hello")
        """

        let snippet = Snippet(parsing: source, sourceFile: swiftSourceFile)
        XCTAssertTrue(snippet.warnings.isEmpty)
    }
}

class SnippetParseMarkerTests: XCTestCase {
    func testParseHideShow() {
        XCTAssertEqual(.visibilityChange(isVisible: true), SnippetParser.tryParseSnippetMarker(from: "// snippet.show", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: true), SnippetParser.tryParseSnippetMarker(from: "// Snippet.Show", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: true), SnippetParser.tryParseSnippetMarker(from: "// SNIPPET.SHOW", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: true), SnippetParser.tryParseSnippetMarker(from: "//      snippet.show", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: true), SnippetParser.tryParseSnippetMarker(from: "//      snippet.show      ", commentStyle: .slashSlash))

        XCTAssertEqual(.visibilityChange(isVisible: false), SnippetParser.tryParseSnippetMarker(from: "// snippet.hide", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: false), SnippetParser.tryParseSnippetMarker(from: "// Snippet.Hide", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: false), SnippetParser.tryParseSnippetMarker(from: "// SNIPPET.HIDE", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: false), SnippetParser.tryParseSnippetMarker(from: "//      snippet.hide", commentStyle: .slashSlash))
        XCTAssertEqual(.visibilityChange(isVisible: false), SnippetParser.tryParseSnippetMarker(from: "//      snippet.hide   ", commentStyle: .slashSlash))

        // Markers need to be a comment.
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "snippet.show", commentStyle: .slashSlash))
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "snippet.hide", commentStyle: .slashSlash))
    }

    func testParseSliceStartAndEnd() {
        XCTAssertEqual(.startSlice(identifier: "foo"), SnippetParser.tryParseSnippetMarker(from: "// snippet.foo", commentStyle: .slashSlash))
        XCTAssertEqual(.startSlice(identifier: "foo"), SnippetParser.tryParseSnippetMarker(from: "//   snippet.foo", commentStyle: .slashSlash))
        XCTAssertEqual(.startSlice(identifier: "foo"), SnippetParser.tryParseSnippetMarker(from: "//   snippet.foo    ", commentStyle: .slashSlash))

        XCTAssertEqual(.endSlice, SnippetParser.tryParseSnippetMarker(from: "// snippet.end", commentStyle: .slashSlash))
        XCTAssertEqual(.endSlice, SnippetParser.tryParseSnippetMarker(from: "// snippet.END", commentStyle: .slashSlash))
        XCTAssertEqual(.endSlice, SnippetParser.tryParseSnippetMarker(from: "//   snippet.end", commentStyle: .slashSlash))
        XCTAssertEqual(.endSlice, SnippetParser.tryParseSnippetMarker(from: "//    snippet.end  ", commentStyle: .slashSlash))
    }

    func testParseHashCommentMarkers() {
        XCTAssertEqual(.visibilityChange(isVisible: true),
                       SnippetParser.tryParseSnippetMarker(from: "# snippet.show", commentStyle: .hash))
        XCTAssertEqual(.visibilityChange(isVisible: false),
                       SnippetParser.tryParseSnippetMarker(from: "# snippet.hide", commentStyle: .hash))
        XCTAssertEqual(.visibilityChange(isVisible: true),
                       SnippetParser.tryParseSnippetMarker(from: "#   snippet.show", commentStyle: .hash))
        XCTAssertEqual(.startSlice(identifier: "foo"),
                       SnippetParser.tryParseSnippetMarker(from: "# snippet.foo", commentStyle: .hash))
        XCTAssertEqual(.endSlice,
                       SnippetParser.tryParseSnippetMarker(from: "# snippet.end", commentStyle: .hash))

        // Hash markers need to be a comment
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "snippet.show", commentStyle: .hash))

        // Hash style should NOT match // comments
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "// snippet.show", commentStyle: .hash))
    }

    func testParseHtmlCommentMarkers() {
        XCTAssertEqual(.visibilityChange(isVisible: true),
                       SnippetParser.tryParseSnippetMarker(from: "<!-- snippet.show -->", commentStyle: .xml))
        XCTAssertEqual(.visibilityChange(isVisible: false),
                       SnippetParser.tryParseSnippetMarker(from: "<!-- snippet.hide -->", commentStyle: .xml))
        XCTAssertEqual(.visibilityChange(isVisible: true),
                       SnippetParser.tryParseSnippetMarker(from: "<!--   snippet.show   -->", commentStyle: .xml))
        XCTAssertEqual(.startSlice(identifier: "foo"),
                       SnippetParser.tryParseSnippetMarker(from: "<!-- snippet.foo -->", commentStyle: .xml))
        XCTAssertEqual(.endSlice,
                       SnippetParser.tryParseSnippetMarker(from: "<!-- snippet.end -->", commentStyle: .xml))

        // HTML markers without closing --> should still work
        XCTAssertEqual(.visibilityChange(isVisible: true),
                       SnippetParser.tryParseSnippetMarker(from: "<!-- snippet.show", commentStyle: .xml))

        // HTML markers need to be a comment
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "snippet.show", commentStyle: .xml))

        // HTML style should NOT match // comments
        XCTAssertNil(SnippetParser.tryParseSnippetMarker(from: "// snippet.show", commentStyle: .xml))
    }
}

// MARK: Multiline Block Comment Tests

class SnippetParseMultilineBlockCommentTests: XCTestCase {
    static let fakeSnippetsDir = URL(fileURLWithPath: "/tmp/MyPackage/Snippets")

    func testParseMultilineBlockCommentHide() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!--
          snippet.hide
        -->
        <!DOCTYPE html>
        <!-- snippet.show -->

        <p>Hello</p>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        XCTAssertEqual("<p>Hello</p>", snippet.presentationCode)
    }

    func testParseMultilineBlockCommentWithSuffixOnMarkerLine() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!--
          snippet.hide -->
        <!DOCTYPE html>
        <!-- snippet.show -->

        <p>Hello</p>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        XCTAssertEqual("<p>Hello</p>", snippet.presentationCode)
    }

    func testParseMultilineBlockCommentWithPrefixOnMarkerLine() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!-- snippet.hide
        -->
        <!DOCTYPE html>
        <!-- snippet.show -->

        <p>Hello</p>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        XCTAssertEqual("<p>Hello</p>", snippet.presentationCode)
    }

    func testParseMultilineCBlockComment() {
        let javaSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.java")

        let source = """
        // A Java example

        /*
          snippet.hide
        */
        import java.util.List;
        // snippet.show

        List<String> items = List.of("a", "b");
        """

        let snippet = Snippet(parsing: source, sourceFile: javaSourceFile)
        XCTAssertEqual("A Java example", snippet.explanation)
        XCTAssertEqual("List<String> items = List.of(\"a\", \"b\");", snippet.presentationCode)
    }

    func testParseMultilineBlockCommentIgnoredWithExtraText() {
        let javaSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.java")

        // Extra text alongside the snippet marker - should be treated as regular content
        let source = """
        // A Java example

        /*
          snippet.hide
          some extra text
        */
        import java.util.List;
        List<String> items = List.of("a", "b");
        """

        let snippet = Snippet(parsing: source, sourceFile: javaSourceFile)
        XCTAssertEqual("A Java example", snippet.explanation)
        // All lines should appear since the block comment is not a snippet marker
        XCTAssertTrue(snippet.presentationCode.contains("/*"))
        XCTAssertTrue(snippet.presentationCode.contains("snippet.hide"))
        XCTAssertTrue(snippet.presentationCode.contains("import java.util.List;"))
    }

    func testParseMultilineBlockCommentIgnoredWithExtraTextAfterMarker() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!--
          snippet.hide another
        -->
        <!DOCTYPE html>
        <p>Hello</p>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        // The multiline block comment is not a valid snippet marker, so all content appears
        XCTAssertTrue(snippet.presentationCode.contains("<!--"))
        XCTAssertTrue(snippet.presentationCode.contains("snippet.hide another"))
        XCTAssertTrue(snippet.presentationCode.contains("<!DOCTYPE html>"))
    }

    func testParseMultilineBlockCommentSlice() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        let source = """
        <!-- An HTML example -->

        <!--
          snippet.body
        -->
        <div>
            <!--
                 Normal multi line comment
            -->
            Content
            <!-- Normal single line comment -->
        </div>
        <!--
          snippet.end
        -->

        <!--
             snippet.something
         -->
        <p>Some other content here</p>
        <!--
             snippet.end
        -->

        <footer>End</footer>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        XCTAssertEqual(2, snippet.slices.count)
        XCTAssertEqual(snippet["body"],
            """
            <div>
                <!--
                     Normal multi line comment
                -->
                Content
                <!-- Normal single line comment -->
            </div>
            """)
        XCTAssertEqual(snippet["something"], "<p>Some other content here</p>")
    }

    func testParseMultilineBlockCommentUnclosed() {
        let htmlSourceFile = Self.fakeSnippetsDir
            .appendingPathComponent("Example.html")

        // An unclosed block comment should just be treated as presentation content
        let source = """
        <!-- An HTML example -->

        <!--
          snippet.hide
        <p>Hello</p>
        """

        let snippet = Snippet(parsing: source, sourceFile: htmlSourceFile)
        XCTAssertEqual("An HTML example", snippet.explanation)
        // All lines after the explanation should be presentation content
        XCTAssertTrue(snippet.presentationCode.contains("<!--"))
        XCTAssertTrue(snippet.presentationCode.contains("snippet.hide"))
        XCTAssertTrue(snippet.presentationCode.contains("<p>Hello</p>"))
    }
}

// MARK: Multiline String Literal Tests

class SnippetParseMultilineStringTests: XCTestCase {
    static let fakeSnippetsDir = URL(fileURLWithPath: "/tmp/MyPackage/Snippets")
    static let fakeSwiftFile = fakeSnippetsDir.appendingPathComponent("Example.swift")

    func testSwiftMultilineStringIgnoresVisibilityMarkers() {
        let source = """
        // snippet.hide
        import Snippets_Example

        // snippet.show
        let _: String = \"\"\"
        Only this part of the code will be shown.

        // snippet.hide

        Snippet markers inside multiline string literals are ignored.

        // snippet.show
        \"\"\"
        """

        let expectedCode = """
        let _: String = \"\"\"
        Only this part of the code will be shown.

        // snippet.hide

        Snippet markers inside multiline string literals are ignored.

        // snippet.show
        \"\"\"
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftHiddenMultilineStringIgnoresShowMarker() {
        let source = """
        // snippet.hide
        import Snippets_Example

        // snippet.show
        // snippet.hide
        let _: String = \"\"\"
        Only this part of the code will be shown.

        // snippet.show

        Snippet markers inside multiline string literals are ignored.

        \"\"\"
        // snippet.show
        let visible = true
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual("let visible = true", snippet.presentationCode)
    }

    func testSwiftMultilineStringIgnoresSliceAndBlockCommentMarkers() {
        let source = """
        // snippet.example
        let text = \"\"\"
        // snippet.end
        // snippet.inner
        /* snippet.hide */ trailing
        /*
          snippet.hide
        */
        \"\"\"
        // snippet.end
        """

        let expectedCode = """
        let text = \"\"\"
        // snippet.end
        // snippet.inner
        /* snippet.hide */ trailing
        /*
          snippet.hide
        */
        \"\"\"
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
        XCTAssertEqual(1, snippet.slices.count)
        XCTAssertEqual(expectedCode, snippet["example"])
        XCTAssertTrue(snippet.warnings.isEmpty)
    }

    func testSwiftExtendedMultilineStringDelimiters() {
        let source = """
        let raw = #\"\"\"
        \"\"\"
        // snippet.hide
        \\#\"\"\"#
        \\\\#\"\"\"#
        // snippet.show
        \"\"\"#
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        let raw = #\"\"\"
        \"\"\"
        // snippet.hide
        \\#\"\"\"#
        \\\\#\"\"\"#
        // snippet.show
        \"\"\"#
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftDoubleHashExtendedMultilineString() {
        let source = """
        let raw = ##\"\"\"
        \"\"\"#
        // snippet.hide
        \"\"\"##
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        let raw = ##\"\"\"
        \"\"\"#
        // snippet.hide
        \"\"\"##
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftEscapedTripleQuotesInsideMultilineString() {
        let source = """
        let s = \"\"\"
        \\"\\"\\"
        // snippet.hide
        \"\"\"
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        let s = \"\"\"
        \\"\\"\\"
        // snippet.hide
        \"\"\"
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftTripleQuotesInCommentsAndSingleLineStringsDoNotStartMultilineString() {
        let source = """
        // A snippet with triple quotes in comments and single-line strings.

        // Comment mentioning \"\"\"
        /* Block comment with \"\"\" */
        let a = "string with \\"\\"\\" quotes"
        let b = #"raw string with \"\"\" quotes"#
        let c = #\"\"\"#
        let d = #\"\"\"a\"#
        let e = 1 /* mid-line block comment
        \"\"\"
        */
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        // Comment mentioning \"\"\"
        /* Block comment with \"\"\" */
        let a = "string with \\"\\"\\" quotes"
        let b = #"raw string with \"\"\" quotes"#
        let c = #\"\"\"#
        let d = #\"\"\"a\"#
        let e = 1 /* mid-line block comment
        \"\"\"
        */
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftInterpolationAndConsecutiveMultilineStrings() {
        let source = """
        let prefix = "value: \\(foo("a\\"b"))" + \"\"\"
        // snippet.hide
        first
        \"\"\" + \"\"\"
        // snippet.hide
        second
        \"\"\"
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        let prefix = "value: \\(foo("a\\"b"))" + \"\"\"
        // snippet.hide
        first
        \"\"\" + \"\"\"
        // snippet.hide
        second
        \"\"\"
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftMultilineStringAfterMultilineBlockComment() {
        let source = """
        // A snippet with a multiline string after a block comment.

        /*
          Not a snippet marker
        */ let s = \"\"\"
        // snippet.hide
        \"\"\"
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        /*
          Not a snippet marker
        */ let s = \"\"\"
        // snippet.hide
        \"\"\"
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testJavaTextBlockIgnoresMarkers() {
        let javaFile = Self.fakeSnippetsDir.appendingPathComponent("Example.java")
        let source = """
        String text = \"\"\"
            // snippet.hide
            /* snippet.hide */
            \\"\\"\\"
            \"\"\";
        // snippet.hide
        int hidden = 1;
        // snippet.show
        int visible = 2;
        """

        let expectedCode = """
        String text = \"\"\"
            // snippet.hide
            /* snippet.hide */
            \\"\\"\\"
            \"\"\";
        int visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: javaFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftUnclosedMultilineStringTreatedAsPresentation() {
        let source = """
        let s = \"\"\"
        // snippet.hide
        still here
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(source, snippet.presentationCode)
    }

    func testPythonMultilineStringsIgnoreMarkers() {
        let pythonFile = Self.fakeSnippetsDir.appendingPathComponent("Example.py")
        let source = """
        single = \"\"\"on one line\"\"\"
        a = \"\"\"
        # snippet.hide
        \"\"\"
        b = '''
        # snippet.hide
        '''
        # snippet.hide
        hidden = True
        # snippet.show
        visible = True
        """

        let expectedCode = """
        single = \"\"\"on one line\"\"\"
        a = \"\"\"
        # snippet.hide
        \"\"\"
        b = '''
        # snippet.hide
        '''
        visible = True
        """

        let snippet = Snippet(parsing: source, sourceFile: pythonFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testJavaScriptTemplateLiteralIgnoresMarkers() {
        let jsFile = Self.fakeSnippetsDir.appendingPathComponent("Example.js")
        let source = """
        const s = `
        \\`
        // snippet.hide
        `;
        // snippet.hide
        const hidden = 1;
        // snippet.show
        const visible = 2;
        """

        let expectedCode = """
        const s = `
        \\`
        // snippet.hide
        `;
        const visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: jsFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testGoRawStringIgnoresMarkersAndDoesNotEscapeBackslash() {
        let goFile = Self.fakeSnippetsDir.appendingPathComponent("Example.go")
        let source = """
        s := `
        // snippet.hide
        trailing backslash \\`
        // snippet.hide
        hidden := 1
        // snippet.show
        visible := 2
        """

        let expectedCode = """
        s := `
        // snippet.hide
        trailing backslash \\`
        visible := 2
        """

        let snippet = Snippet(parsing: source, sourceFile: goFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testKotlinRawMultilineStringIgnoresMarkersAndBackslashBeforeClose() {
        let kotlinFile = Self.fakeSnippetsDir.appendingPathComponent("Example.kt")
        let source = """
        val s = \"\"\"
        // snippet.hide
        \\
        \"\"\"
        // snippet.hide
        val hidden = 1
        // snippet.show
        val visible = 2
        """

        let expectedCode = """
        val s = \"\"\"
        // snippet.hide
        \\
        \"\"\"
        val visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: kotlinFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testCSharpRawAndVerbatimStringsIgnoreMarkers() {
        let csharpFile = Self.fakeSnippetsDir.appendingPathComponent("Example.cs")
        let source = """
        var raw = \"\"\"\"
        \"\"\"
        // snippet.hide
        \"\"\"\";
        var verbatim = @"
        ""escaped""
        // snippet.hide
        ";
        // snippet.hide
        var hidden = 1;
        // snippet.show
        var visible = 2;
        """

        let expectedCode = """
        var raw = \"\"\"\"
        \"\"\"
        // snippet.hide
        \"\"\"\";
        var verbatim = @"
        ""escaped""
        // snippet.hide
        ";
        var visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: csharpFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testTomlLiteralMultilineStringIgnoresMarkers() {
        let tomlFile = Self.fakeSnippetsDir.appendingPathComponent("Example.toml")
        let source = """
        path = 'C:\\Users\\'
        body = '''
        # snippet.hide
        \\'''
        # snippet.hide
        hidden = true
        # snippet.show
        visible = true
        """

        let expectedCode = """
        path = 'C:\\Users\\'
        body = '''
        # snippet.hide
        \\'''
        visible = true
        """

        let snippet = Snippet(parsing: source, sourceFile: tomlFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftNestedMultilineStringInsideInterpolation() {
        let source = """
        let s = \"\"\"
        value: \\(foo(\"\"\"
        // snippet.hide
        \"\"\"))
        // snippet.hide
        still inside outer string
        \"\"\"
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        let s = \"\"\"
        value: \\(foo(\"\"\"
        // snippet.hide
        \"\"\"))
        // snippet.hide
        still inside outer string
        \"\"\"
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testSwiftNestedBlockCommentWithTripleQuotesDoesNotCorruptState() {
        let source = """
        // Nested block comment test

        /*
          /* inner */ let fake = \"\"\"
        */
        // snippet.hide
        let hidden = 1
        // snippet.show
        let visible = 2
        """

        let expectedCode = """
        /*
          /* inner */ let fake = \"\"\"
        */
        let visible = 2
        """

        let snippet = Snippet(parsing: source, sourceFile: Self.fakeSwiftFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testJavaScriptNestedTemplateLiteralInterpolation() {
        let jsFile = Self.fakeSnippetsDir.appendingPathComponent("Example.js")
        let source = """
        const a = `outer ${`
        // snippet.hide
        inner
        `}
        // snippet.hide
        still inside a`;
        const b = `outer ${fn(`x` + `y`)} ${"`"}
        // snippet.hide
        still inside b`;
        // snippet.hide
        const hidden = 1;
        // snippet.show
        const visible = 2;
        """

        let expectedCode = """
        const a = `outer ${`
        // snippet.hide
        inner
        `}
        // snippet.hide
        still inside a`;
        const b = `outer ${fn(`x` + `y`)} ${"`"}
        // snippet.hide
        still inside b`;
        const visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: jsFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testJSXTextApostropheBeforeTemplateLiteral() {
        let jsxFile = Self.fakeSnippetsDir.appendingPathComponent("Example.jsx")
        let source = """
        const el = <p>It's {`
        // snippet.hide
        inside template
        `}</p>;
        // snippet.hide
        const hidden = 1;
        // snippet.show
        const visible = 2;
        """

        let expectedCode = """
        const el = <p>It's {`
        // snippet.hide
        inside template
        `}</p>;
        const visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: jsxFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testCSharpInterpolatedVerbatimString() {
        let csharpFile = Self.fakeSnippetsDir.appendingPathComponent("Example.cs")
        let source = """
        var a = @$"
        // snippet.hide
        hello {name}
        ";
        var b = $@"
        // snippet.hide
        world {name}
        ";
        // snippet.hide
        var hidden = 1;
        // snippet.show
        var visible = 2;
        """

        let expectedCode = """
        var a = @$"
        // snippet.hide
        hello {name}
        ";
        var b = $@"
        // snippet.hide
        world {name}
        ";
        var visible = 2;
        """

        let snippet = Snippet(parsing: source, sourceFile: csharpFile)
        XCTAssertEqual(expectedCode, snippet.presentationCode)
    }

    func testKotlinAndTomlTrailingQuotesBeforeClosingDelimiter() {
        let kotlinFile = Self.fakeSnippetsDir.appendingPathComponent("Example.kt")
        let kotlinSource = """
        val s = \"\"\"
        hello\"\"\"\" + \"\"\"
        // snippet.hide
        \"\"\"
        // snippet.hide
        val hidden = 1
        // snippet.show
        val visible = 2
        """
        let kotlinExpected = """
        val s = \"\"\"
        hello\"\"\"\" + \"\"\"
        // snippet.hide
        \"\"\"
        val visible = 2
        """
        XCTAssertEqual(kotlinExpected, Snippet(parsing: kotlinSource, sourceFile: kotlinFile).presentationCode)

        let tomlFile = Self.fakeSnippetsDir.appendingPathComponent("Example.toml")
        let tomlSource = """
        arr = [\"\"\"hello\"\"\"\", \"\"\"
        # snippet.hide
        \"\"\"]
        lit = ['''hello'''', '''
        # snippet.hide
        ''']
        # snippet.hide
        hidden = true
        # snippet.show
        visible = true
        """
        let tomlExpected = """
        arr = [\"\"\"hello\"\"\"\", \"\"\"
        # snippet.hide
        \"\"\"]
        lit = ['''hello'''', '''
        # snippet.hide
        ''']
        visible = true
        """
        XCTAssertEqual(tomlExpected, Snippet(parsing: tomlSource, sourceFile: tomlFile).presentationCode)
    }
}
