extension ManualPage {
    static let about = ManualPage(id: "about", part: .start, title: "About this manual", markdown: #"""
    # About this manual

    This is the Polytope manual, a beta: the writing is still in progress, and some sections are short.

    ## What is here

    **Using Polytope** covers the whole app, briefly: the step grid, track settings, pitch, the rhythm generators, every synthesis engine, the effects, the Mixer, LFO routing, the master bus, export, presets and sessions, Preferences and the keyboard shortcuts. Each page says what a control does and when to reach for it.

    **In depth** is for the curious: it explains how things work inside. It covers the synthesis engines by family (drums, physical models, oscillators), the rhythm algorithms, the filter models, the delays, the reverbs and the master-bus chain, with where each idea comes from and how to get the most out of it. Each engine and rhythm mode in Part 1 links to its In depth section with **How it works**.

    ## Finding your way

    - The sidebar lists every page. Open a chapter with its arrow to see its sections, and click a section to jump to it. Type in the search field to find a page by any word in its title or text; pages whose title matches come first.
    - Links in the text, like [Getting started](manual:getting-started), jump to another page.
    - The small **?** buttons in the editor, the Mixer, the LFO Routing window, the Export sheet and Preferences open this manual at the matching page.
    - Help > Polytope Manual (Option+Cmd+?) reopens the manual at the page you last read; after a restart it opens on this page.

    ## What's New

    Help > What's New in Polytope lists what is new and changed in every build of this version, such as all of 0.9 (0.9.0, 0.9.1, 0.9.2), newest first. The same window opens by itself the first time you launch a new build, listing what changed since the build you last opened; **Show all of 0.9** at its bottom lists the whole version. The window also lists the known issues of the newest build.

    ## About Polytope

    Polytope > About Polytope shows the version and build you are running, marked Beta before version 1.0, and the date the build was released. It also lists the copyright and where Polytope came from. **Acknowledgements** shows the licence and credits in full. The **Manual** and **What's New** buttons open those windows.

    ## Something missing or wrong?

    If the manual leaves out something you needed, or says something the app does not do, please tell us through TestFlight's feedback. Name the page and what you were trying to do.

    New to Polytope? Start with [Getting started](manual:getting-started).
    """#)
}
