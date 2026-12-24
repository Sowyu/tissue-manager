import Testing
@testable import TissueTerminal

@Test func ownColoursWinOverTheTheme() {
    let themes = ["Light": "background = #ffffff\nforeground = #000000\npalette = 1=#aa0000"]
    let config = GhosttyConfig(parsing: "foreground = #333\ntheme = light:Nope,dark:Light") { themes[$0] }
    #expect(config.background == RGB(0xFFFFFF) && config.foreground == RGB(0x333333) && config.palette[1] == RGB(0xAA0000))
}

@Test func theFirstFontIsTheMainOne() {
    #expect(GhosttyConfig(parsing: "font-family = Menlo\nfont-family = PingFang SC").fontFamily == "Menlo")
    #expect(GhosttyConfig(parsing: "font-family = Menlo\nfont-family = \"\"\nfont-family = Monaco").fontFamily == "Monaco")
}
