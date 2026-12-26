**New in 0.1.9: allowing apps on macOS 27.3**

The Allow buttons of 0.1.8 did nothing: from macOS 27.3, the system shows its dialog only for
apps that Apple approved as assistive technology. Gustave now gives the steps instead, and one
button opens the right place in System Settings.

If you allow only the apps you choose, scroll inversion stopped without saying so. Gustave now
follows each allowed app separately. This part has not been tried on a Mac set up that way yet:
if scrolling is not inverted over an allowed app, please open an issue.

macOS 15 to 27.2 work as before, with the system's own dialog.
