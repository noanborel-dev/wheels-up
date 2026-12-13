# Wheels Up

A focus timer for the Mac where every work block is a flight. Pick how long you want to work, pick a plane, pick where that gets you, tear off the boarding pass and take off. The flight lasts exactly as long as your block, over a real satellite map.

![The flight screen](shots/flying-final.png)

## Get it

Download **WheelsUp.dmg** from the [latest release](https://github.com/noanborel-dev/wheels-up/releases/latest), open it and drag Wheels Up into Applications. It is free, with no account.

## Build it yourself

You need a Mac on macOS 14 or newer (the glass panels look best on macOS 26) and Xcode, which is free on the App Store. Open Xcode once so it finishes installing.

In Terminal:

```bash
git clone https://github.com/noanborel-dev/wheels-up.git
cd wheels-up
./build.sh
open WheelsUp.app
```

The first build takes a minute or two. After that, `open WheelsUp.app` is all you need. To update later: `git pull`, then `./build.sh` again.

## Connect your calendar

The first screen offers this, bottom left. Events with no guests that last between 20 minutes and 5 hours show up as flights you can board with one click. You can also skip it and just press **Start a flight**.

**Apple Calendar:** press **Apple Calendar** and allow access when macOS asks. That's it. If your Google account is already added to the Calendar app on your Mac, this covers Google too.

**Google Calendar directly:**

1. Press **Google Calendar**, then **Open Google Calendar settings**.
2. In the left column, under **Settings for my calendars**, click your calendar's name.
3. Scroll down to **Integrate calendar**.
4. Next to **Secret address in iCal format**, click the copy button.
5. Paste it into Wheels Up and press **Link**.

Treat that address like a password: anyone who has it can read your calendar. Wheels Up keeps it only on your Mac.

To switch calendars later, right-click the list of flights and choose **Change calendar…**.

## Sound and Spotify

On the destination screen, the menu top right picks what you hear in the air: cabin hum, rain, Spotify or nothing. In flight, click the disc top left to pause or play, and hover over it to switch.

Spotify appears in the menu when the Spotify app is installed on your Mac. The first time, macOS asks whether Wheels Up may control Spotify: say yes. Paste a playlist link in the field that appears if you want a particular playlist; leave it empty to carry on with whatever was playing.

## Optional: Do Not Disturb while you fly

Make two shortcuts in the Shortcuts app, named exactly **WheelsUp On** and **WheelsUp Off**, that turn a Focus on and off. Wheels Up runs them at takeoff and landing. Without them nothing happens.

## What leaves your Mac

- Map pictures come from Apple Maps.
- Destination photos are looked up on Wikipedia, by city name and airport position.
- Your calendar is read from Apple Calendar on the Mac, or straight from the Google address you pasted.

Nothing else is sent anywhere, and there is no account.

## Credits and licence

The aircraft models come from the FlightGear community hangar and are under the GNU GPL v2; see [Models/CREDITS.md](Models/CREDITS.md). The airport list is from OurAirports (public domain). Because the models are GPL, share this project only together with its source, as this repository does.
