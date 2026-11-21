# Presentation Mode

With desktop PowerPoint open on Windows, connect your phone and choose **Menu → Presentation Mode** in RemoteLink. Bring the slide show to the front. Use **Previous** and **Next** to navigate. You can also start or end the show from the phone.

Turn on **Laser pointer** and touch or drag on the aiming pad. The pad maps to the PowerPoint slide-show window. Turn the switch off to restore the arrow. The laser switch appears when the connected Windows companion supports it. PowerPoint for Windows supplies the native laser. [Microsoft's PowerPoint pointer shortcuts](https://support.microsoft.com/en-us/accessibility/powerpoint/use-keyboard-shortcuts-to-deliver-powerpoint-presentations)

Slide and toggle commands use the existing authenticated, reliable control channel and wait for a Windows acknowledgement. The session deduplicates command IDs. Aiming sends bounded absolute positions and coalesces close updates. Windows ignores positions whenever the original slide show has lost focus or the laser is off.

Leaving Presentation Mode or backgrounding the phone app requests laser shutoff. Windows also attempts to restore the arrow when the input session closes. If focus has already moved away from the slide show, RemoteLink leaves the background window alone. Return to the slide show and use the laser switch or PowerPoint's Ctrl+A shortcut to restore the arrow.
