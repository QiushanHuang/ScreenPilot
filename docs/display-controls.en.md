# ScreenPilot display controls

[Back to the English guide](../README.md#english) · [简体中文](display-controls.md)

## Language and navigation

Choose **Settings → General → Language** on the Mac. On Windows, choose **Language** during setup or in **Pairing and settings**. Select System, English or Simplified Chinese. The choice is saved on each computer. It changes app labels, menus, messages and diagnostics without renaming displays or editing presets. Hardware-provided names, operating system messages and technical logs can appear in their original language.

Use **⌘1–⌘4** for Displays, Presets, Switch Hosts and Settings. The sidebar shows the selected page with a tinted background and keyboard focus with a narrow accent. Tab moves between controls. The recovery shortcut **⌃⌥⌘R** is reserved and available globally if registration succeeds.

## Pick a display

Use **Identify** to show numbers. Select the matching tile in the layout to find the controls. Rename identical displays with **… → Rename**. A display number can change when cables move. A saved brightness route or output action also checks device identity and the port.

In **Settings → Menu Bar**, choose **Each display**, **Current display** or **Combined**. The combined slider shows the average for that control. Dragging sets one level across eligible displays. Clicking without moving preserves differences. To recall independent levels, choose **Presets → Save Current Scene**. The practice slider in settings changes no display.

## Brightness and audio

- **Automatic** uses native control for compatible Apple panels and DDC/CI for supported external monitors. Third-party HDR displays default to software dimming, as do connections without valid hardware readings.
- **Hardware Backlight** changes the reported hardware level. A picture preset may ignore it. If the value changes but the image does not, choose **Brightness Method → Software Dimming** for that monitor.
- **Software Dimming** keeps the hardware backlight setting. At 100% the software layer is clear. The lower limit is 5%. Use Blackout for a completely hidden picture.
- **Volume** and **contrast** require valid readings on that connection. Click the speaker to mute. ScreenPilot can remember a safe previous volume and set volume to zero. Hardware mute requires a verified mute register and the per-display option.
- **Detect** checks one display. **Diagnostics** shows the channels and device responses. At 100% software brightness, a compatible external display can preview 80% for three seconds. Changing the level during the preview cancels the automatic return.

When using an external monitor, enable DDC/CI in its physical menu. A hub may pass video but block control requests. If available, compare with a direct DisplayPort connection.

## Sleep Mode and recovery

Sleep Mode is for a Mac with an active built-in display. The Mac stays awake. Open **Settings → Sleep** or use the settings button beside **Sleep Mode**. Saving preferences does not adjust any display.

| On entry | Effect |
| --- | --- |
| Automatic | Use the available brightness route for the built-in display. The initial level is one standard step, about 6%. Set 5–100% with the slider or stepper. |
| Software only | Dim the built-in picture without writing a hardware backlight value. |
| Keep current | Leave built-in brightness alone while acting on the external displays. |
| External displays | Stop output, keep a black cover over each external desktop or leave those displays on. Stopping output can move windows. Displays without a safe hardware identity use a cover. |

To leave, choose **Exit Sleep Mode** or **Restore All**. The default restores individual levels after reconnection. Brightness routing uses current hardware capability and HDR status, respecting explicit per-display preferences. No OS ambient-light setting changes.

| Recovery option | Brightness after sleep |
| --- | --- |
| Previous levels | Each matched display returns to its own pre-sleep brightness. |
| Match built-in | Use the built-in display’s pre-sleep level for all matched displays. |
| Set one level | Use the chosen 5–100% for each matched display. |
| Picture only | Clear covers and reconnect outputs. Hardware backlight stays at the current level. |

A snapshot lasts for the current sleep session and is never loaded at startup. Replacement displays, ambiguous identities and disabled controls are skipped. A manual brightness adjustment made while reconnection is pending takes priority. A second Restore All cancels pending brightness changes. If the topology changes during a write, the snapshot is kept. Choose Restore All again once the connection has settled. Outside Sleep Mode, **Restore All** clears dimming and reconnects stopped outputs without resetting hardware backlight.

**Blackout** leaves the desktop in place. Click it to restore, or choose **Keep Blackout** during the 12-second preview. **Stop Output** removes a desktop. Its default preview reconnects in 15 seconds. Hardware Sleep and input switching depend on the monitor. Keep a physical way to wake it or select the original input.

## Keyboard and advanced controls

Standard media keys need macOS Accessibility permission. Custom shortcuts do not. ScreenPilot pauses media keys and brightness sync while MonitorControl is running. Standard volume keys stay with macOS if the selected audio output has native volume.

| Hold while pressing a brightness key | Effect |
| --- | --- |
| Control | Built-in display |
| Control + Command | External displays |
| Shift + Option | Fine steps |
| Control + Option + Command | Contrast on supported displays |

Change the keyboard target to the pointer, front window, main display or all eligible displays. External volume can also follow the audio device name. If two names match, specify the correct audio device per display. Optional Apple brightness sync follows the change in native brightness, retaining the starting differences.

**Per Display → Configure** allows separate calibration of brightness, volume and contrast. Set minimum and maximum raw values, curve and direction only if needed. The hardware/software crossover reserves the lower part of the slider for extra software dimming. Overlays are the default. Gamma dimming can conflict with color-management software.

DDC detection can be manual or make up to five read attempts. Extended delay is for slower monitors. VCP codes are hexadecimal. Brightness accepts 10 or 6B, volume 62 and contrast 12. Only verified channels can receive a write. Resetting a display’s controls does not erase its name, pairing or saved presets.
