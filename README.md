<p align="center">
    <img src=".github/images/logo.png" style="display: block; margin: auto" alt="GITS">
</p>

# Ghost In The Replay

Assetto Corsa app displaying the ghost in replays.

In hotlap mode, when the player races against a ghost then GITR saves a copy of its `.ghost` file into the replay.

## Getting started

### Requirements

- Assetto Corsa (Jul 3, 2024 update)
- Content Manager
- Custom Shaders Patch 0.3.0+

The development was done on CSP 0.3.2-preview2 but the application does not rely on changes done since 0.3.0.

### Installation

Download `gitr.zip` attached to the latest version and drag-and-drop the archive into Content Manager.

## Features

**The ghost car will be displayed only if you have the car installed.**

### Appearance

The ghost car will be displayed with the skin used by the owner if the information is available (stored in `.ghost` files since CSP 0.3.0).

<p align="center">
    <img src=".github/images/skin.png" style="display: block; margin: auto" alt="Skin">
</p>

### Animation

The ghost car's body, wheels and suspensions will be animated smoothly based on positions/rotations stored inside the `.ghost` file.

<p align="center">
    <img src=".github/images/animation.gif" style="display: block; margin: auto" alt="Animation">
</p>

### Lights

During the night, the lights of the ghost car are enabled based on information available in:

- `%CAR_INSTALL_DIR%\extension\ext_config.ini`
- `%USERPROFILE%\Documents\Assetto Corsa\cfg\extension_cars_guessed\%CAR_ID%.ini`
- `%AC_INSTALL_DIR%\extension\config\cars\loaded\%CAR_ID%.ini`
- `.ini` files inside the car's `data.acd`

<p align="center">
    <img src=".github/images/lights.png" style="display: block; margin: auto" alt="Lights">
</p>

#### Brake lights

The brake lights will match the brake input of the ghost car's owner (stored in `.ghost` files since CSP 0.3.0).

<p align="center">
    <img src=".github/images/brake_lights.gif" style="display: block; margin: auto" alt="Brake lights">
</p>

#### Headlights

If the information is available then headlights are enabled.

<p align="center">
    <img src=".github/images/headlights.gif" style="display: block; margin: auto" alt="Headlights">
</p>

#### Day/night transitions

The `lights.ksanim` of the car will be used during these transitions and headlights will fade in or fade out.

<p align="center">
    <img src=".github/images/headlights_animations.gif" style="display: block; margin: auto" alt="Headlights animations">
</p>

### Ghost override

You can change the currently displayed ghost with another ghost.

<p align="center">
    <img src=".github/images/override.png" style="display: block; margin: auto" alt="Ghost override">
</p>
