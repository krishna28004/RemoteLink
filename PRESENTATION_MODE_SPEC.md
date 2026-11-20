# Presentation mode specification

Future Flutter screen: show the connected PC, large Previous and Next controls, Start and End, a separate Laser toggle, and Back to Touchpad. Use large touch targets and haptics. Enable controls on an authenticated input session independent of video.

Define typed next, previous, start and end actions with per-session command IDs. The PC validates the session and foreground slideshow context before applying input. Use reliable ordered delivery and deduplicate within a bounded session window. Use PowerPoint's documented controls only after compatibility testing.

Compare native PowerPoint laser and a transparent no-focus overlay. Make laser availability explicit. Overlay acceptance requires projected-display targeting, DPI and mixed-monitor coordinates, desktop lock handling, and no focus or click interception. On disconnect, revocation or exit, remove the overlay and release any held buttons or modifiers. No implementation or PowerPoint result is claimed here.
