// The wallpaper on screen and what its source says of it, as `wallhelper
// info` prints them ("key:  value" lines; a key with nothing to say is
// left out). All empty if wallhelper has no wallpaper to report.
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: wallpaper

    property string file: ""
    property string title: ""
    property string place: ""

    Process {
        running: true
        command: ["wallhelper", "info"]

        stdout: StdioCollector {
            onStreamFinished: {
                const info = {};
                for (const line of text.split("\n")) {
                    const m = line.match(/^(\w+):\s*(.*)$/);
                    if (m)
                        info[m[1]] = m[2];
                }
                wallpaper.title = info.title ?? "";
                wallpaper.place = info.place ?? "";
                wallpaper.file = info.file ?? "";
            }
        }
    }
}
