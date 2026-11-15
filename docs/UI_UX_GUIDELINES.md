# UI and interaction guidelines

Use a simple layout, system fonts, strong contrast, large targets and a dark/light theme that follows device preferences. Give connection status a text label as well as a color. Keep the controller top bar fixed, the main surface the biggest region, and distinct left and right buttons within thumb reach. Show a brief response on a tap. Reduce animations with the platform preference. Keep the layout operable with keyboard navigation and screen readers.

Use single-pointer movement and tap detection, and switch to scrolling when two fingers are present. Cancel pending taps when a second pointer arrives. On rotation, pointer cancellation or visibility loss, reset gesture state. Never send unintended events across reconnect. A keyboard toggle focuses a visible text field from a deliberate tap and keeps composition, backspace and shortcuts usable. Report sending failures near the affected control.

Check portrait and landscape at 320–480 px, text zoom, reachability, Gboard composition, and the desktop's high-contrast mode before sign-off.
