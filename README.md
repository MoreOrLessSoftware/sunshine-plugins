# Sunshine plugins

Updates of the plugins that come with [Sunshine for Windows Experimental](https://github.com/MoreOrLessSoftware/Sunshine),
so they can be fixed without a new version of Sunshine. There's nothing to download here by hand: Sunshine finds the
updates on the **Plugins** page of its web UI.

The plugins' code is in the Sunshine repository, under
[`src_assets/windows/assets/plugins`](https://github.com/MoreOrLessSoftware/Sunshine/tree/mlsoft-custom/src_assets/windows/assets/plugins).

## Publishing an update

1. In Sunshine, change the plugin and raise the `version` in its `plugin.json`. Set `requires_api` if it needs a newer
   level of plugin support. Push the change.
2. Here, run **Actions > Publish plugins** with the plugins to publish, such as `steam playnite`, or `all`.
3. Look over the draft release it makes, and publish it as the latest release. Sunshine offers the updates from then on.

Only the plugins you name are updated; the others are carried over from the previous release. The workflow stops when a
plugin's files changed but its version didn't, and while another draft is waiting.

`xgpad` and `virtual-hid` can't be published here. They depend on the Sunshine they come with.

To take back an update, publish a fixed one with a higher version. Sunshine never goes back to a lower version by
itself, but *Use the bundled version* on the plugin's page does.

## The releases

Each release has `catalog.json` and a zip file for each plugin. Sunshine reads the catalog of the latest release:

```json
{
  "plugins": {
    "steam": {
      "version": "1.0.1",
      "url": "steam-1.0.1.zip",
      "sha256": "...",
      "requires_api": 1
    }
  }
}
```

To make a release's files on your own PC, run `pack.ps1` in PowerShell 7 with a clone of Sunshine:

```powershell
./pack.ps1 -Sunshine ../sunshine -Plugins all -Out out
```
