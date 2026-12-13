# Godot Voxel Destruction

> [!IMPORTANT]
> A COMPLETE REWRITE is in the works!! The plan is to cut out all unnecessary features and to make core mechanics complete and stable. =D
> I'm shifting focus to making this give you the foundation required to make voxel destruction and letting the you build from there!

> [!IMPORTANT]
> This project is **NOT** vibe-coded. I do not know why copilot is listed as a *contributor* as it  
> has no co-authors or contributions in any commit, but I guess GitHub is doing whatever now.
# Godot Voxel Destruction

![Godot Voxel Destruction](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/blob/main/Screenshots/front_page.png)

A flexible and efficient voxel-based destruction system for Godot 4.1+. This addon allows you to create dynamic, destructible objects from `.vox` files.  
Please check out the [roadmap](https://github.com/users/Terabase-Studios/projects/2)!

---
## Community
There is a [discord](https://discord.gg/HECcXhdvUg) server with a channel for Voxel Destruction!


## Features

*   **Custom Importer:** Includes a custom importer for MagicaVoxel `.vox` files.
*   **High Performance:** Utilizes `MultiMeshInstance3D` for high-performance rendering of voxels.
*   **Debris Modes:** Offers multiple debris modes for varying levels of realism and performance.
*   **Dithering:** Supports adjustable dithering effects for enhanced visual realism during destruction.
*   **Easy Integration:** Designed for seamless integration into existing Godot projects.
*   **VoxelObject Health and Damage tracking:** Mark voxels and track health for enemies or indivisual voxels.
*   **Custom Monitors:** View VoxelDestruction specific statistics real time in Debugger/Monitors.
*   **Custom Project Settings:** Change VoxelDestruction specific settings built into the ProjectSettings.
*   **Heavy Multithreading:** Takes pressure of the main thread for smooth destruction.  

## Installation

You can install Voxel Destruction using any of the following methods:

### 1. Within Godot (Recommended)

1. Open the **AssetLib** tab in the Godot editor.
2. Search for **"Voxel Destruction"**.
3. Select the addon and click **Download**.
4. Click **Install**.

### 2. Download: [GitHub Releases](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/releases) / [Godot Marketplace](https://store.godotengine.org/asset/terabase-studios/voxel-destruction/)

1. Visit one of the project's pages linked above.
2. Download the latest release (`.zip`).
3. Extract the archive into your project's `addons/` folder.
4. Ensure the addon is located in: `addons/`

### Enable the Plugin

After installing through any method:

1. Open **Project → Project Settings → Plugins**.
2. Locate **Voxel Destruction**.
3. Click **Enable**.

The plugin is now ready to use.
## Getting Started

1.  **Import a `.vox` file:**
	*   Drag and drop a `.vox` file into your project's file system.
    *   The custom importer will automatically create a `VoxelResource` file.

2.  **Create a `VoxelObject`:**
    *   Add a `VoxelObject` node to your scene.
    *   In the Inspector, assign the `VoxelResource` you just created to the `Voxel Resource` property of the `VoxelObject`.
    *   Click the `(Re)populate Mesh` button at the top of the Inspector.

3.  **Create a `VoxelDamager`:**
    *   Add a `VoxelDamager` node to your scene. This is an `Area3D` that defines the area of effect for damage.
    *   Add a `CollisionShape3D` to the `VoxelDamager` with a `BoxShape3D`. The size of the box determines the range of the damager.

4.  **Damage the `VoxelObject`:**
    *   Call the `hit()` function on the `VoxelDamager` to damage any `VoxelObject`s within its range.

    ```gdscript
    # Example of how to use the VoxelDamager
    func _physics_process(delta):
        if Input.is_action_just_pressed("fire"):
            $VoxelDamager.hit()
    ```

## Project State
This project **is** active! I cycle back to this project here or there, so if you see a lag in commits don't worry about the project being abandoned. All issues and pull requests will be addressed promptly.

## Contribution
I want to make this the best addon it can be! Feel free to open an issue or pull request. If you need any assistance what so ever, please reach me at support@terabasestudios.com =)

## API Reference

### VoxelDamager

*   `hit()`: Damages all `VoxelObject`s within the damager's range.

## Contributing

Contributions are welcome! If you find a bug or have an idea for a new feature, please open an issue on the GitHub repository.

## License

This addon is licensed under the MIT License. See the `LICENSE` file for more details.
![Godot Voxel Destruction](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/blob/main/Screenshots/Demo.png)
![Godot Voxel Destruction](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/blob/main/Screenshots/Monitors.png) 
![Godot Voxel Destruction](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/blob/main/Screenshots/Settings.png)
![Godot Voxel Destruction](https://github.com/Terabase-Studios/Godot-Voxel-Destruction/blob/main/Screenshots/Lochs_Cat.png)
