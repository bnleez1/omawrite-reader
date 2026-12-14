import QtQuick
import QtWebEngine

WebEngineView {
    id: webView

    property string embedUrl: ""
    property color frameBackground: "#101010"

    signal fullscreenToggled(bool fullscreen)

    function escapeAttr(value) {
        return String(value || "")
            .replace(/&/g, "&amp;")
            .replace(/"/g, "&quot;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");
    }

    function loadEmbed() {
        if (!embedUrl || embedUrl.length === 0)
            return;
        var bg = String(frameBackground);
        var src = escapeAttr(embedUrl);
        var html = "<!DOCTYPE html><html><head><meta charset=\"utf-8\">"
            + "<meta name=\"referrer\" content=\"strict-origin-when-cross-origin\">"
            + "<style>html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:" + bg + ";}"
            + "iframe{border:0;width:100%;height:100%;display:block;}</style>"
            + "</head><body>"
            + "<iframe src=\"" + src + "\" "
            + "referrerpolicy=\"strict-origin-when-cross-origin\" "
            + "allow=\"accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share; fullscreen\" "
            + "allowfullscreen></iframe>"
            + "</body></html>";
        loadHtml(html, "https://omawrite.local/");
    }

    backgroundColor: frameBackground
    settings.fullScreenSupportEnabled: true
    settings.playbackRequiresUserGesture: false
    settings.localContentCanAccessRemoteUrls: true

    Component.onCompleted: loadEmbed()
    onEmbedUrlChanged: loadEmbed()

    onFullScreenRequested: function(request) {
        request.accept();
        fullscreenToggled(request.toggleOn);
    }

    onNewWindowRequested: function(request) {
        if (request.requestedUrl && String(request.requestedUrl).length > 0)
            Qt.openUrlExternally(request.requestedUrl);
    }
}
