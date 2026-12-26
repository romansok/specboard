import Core

@MainActor
func checkMarkdown() {
    let md = "# T\npara\nmore\n- x\n  - [ ] todo\n- [x] did\n1. one\n```\n# code\n```\n| a | b |\n|---|---|\n| 1 | 2 |\n> q"
    check(Markdown.parse(md) == [
        .heading(1, "T"), .paragraph("para\nmore"), .bullet(indent: 0, marker: "•", text: "x"),
        .check(indent: 1, done: false, text: "todo", line: 4), .check(indent: 0, done: true, text: "did", line: 5),
        .bullet(indent: 0, marker: "1.", text: "one"), .code("# code"), .table([["a", "b"], ["1", "2"]]), .quote("q"),
    ], "markdown blocks")
    check(Markdown.toggle(md, line: 4).contains("  - [x] todo"), "toggle checkbox")
    check(Markdown.isRTL("**שלום** x") == true && Markdown.isRTL("API של הסוכן") == true
        && Markdown.isRTL("- [x] לבדוק latency") == true && Markdown.isRTL("`run()` מפעיל") == true
        && Markdown.isRTL("2. Deploy לסביבת staging") == true
        && Markdown.isRTL("Use the word שלום here") == false && Markdown.isRTL("- 12") == nil, "line direction")
    check(Markdown.directions("שלום\n- \n```\nשלום\n```\n\nhello") == [true, true, false, false, false, true, false], "directions in a document")
    check(Markdown.directions("") == [false] && Markdown.directions("\n- \nhello") == [false, false, false] && Markdown.directions("\n- \nשלום") == [true, true, true], "text that doesn't start with words follows the first words, and is left to right when empty")
    check(Markdown.continuation(of: "  - [x] א") == "  - [ ] " && Markdown.continuation(of: "9. a") == "10. "
        && Markdown.continuation(of: "- ") == "" && Markdown.continuation(of: "a") == nil, "list continuation")
    check(Markdown.parse("a\n---\n| x |\n|--|\ny\n12) z\n\t* t\n-\n#no\n####### x") == [
        .paragraph("a"), .rule, .table([["x"]]), .paragraph("y"), .bullet(indent: 0, marker: "12)", text: "z"),
        .bullet(indent: 1, marker: "•", text: "t"), .bullet(indent: 0, marker: "•", text: ""), .paragraph("#no\n####### x"),
    ], "blocks next to each other")
    check(Markdown.parse("") == [] && Markdown.parse("```\nopen") == [.code("open")] && Markdown.parse("|--|") == [], "empty, unfinished and separator-only documents")
    check(Markdown.toggle("- [x] a", line: 0) == "- [ ] a" && Markdown.toggle("text", line: 0) == "text" && Markdown.toggle("- [ ] a", line: 9) == "- [ ] a", "only checkboxes are toggled")
}
