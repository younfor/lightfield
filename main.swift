import Cocoa
import WebKit

let args = Array(CommandLine.arguments.dropFirst())
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
func input(_ type:String) -> [String:Any] {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard data.count <= 4_194_304, let value=String(data:data,encoding:.utf8), !value.isEmpty else { fail("Expected UTF-8 input, up to 4 MiB") }
    if type == "--json" {
        guard let obj = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let kind = obj["kind"] as? String, ["text","bars","html"].contains(kind)
        else { fail("Expected an object with kind text, bars or html") }
        return obj
    }
    return ["kind":String(type.dropFirst(2)), "body":value]
}
let mode = args.first ?? "--demo"
let payload:[String:Any]
switch mode {
case "--text", "--json", "--html", "--canvas": payload=input(mode)
case "--demo","--test": payload=["kind":"demo"]
default: fail("Lightfield [--demo | --canvas [width height] | --text | --html | --json]   (input on stdin)")
}
let test = mode == "--test"
let freeform = mode == "--canvas"
var design=NSSize(width:1140,height:680)
if freeform && args.count > 1 {
    guard args.count == 3, let w=Int(args[1]),let h=Int(args[2]),
          (180...2400).contains(w), (100...1600).contains(h) else {
        fail("Canvas expects width 180…2400 and height 100…1600")
    }
    design=NSSize(width:w,height:h)
}
class FieldPanel:NSPanel {
    var handle=NSRect.zero
    override func sendEvent(_ event:NSEvent) {
        if event.type == .leftMouseDown {
            let p=event.locationInWindow
            if event.modifierFlags.contains(.option) || handle.contains(NSPoint(x:p.x,y:frame.height-p.y)) {
                performDrag(with:event)
                return
            }
        }
        super.sendEvent(event)
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { NSApp.terminate(nil) }
}
class Stage:NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var panel:FieldPanel!
    var web:WKWebView!
    var timer:Timer?
    var compact=false
    // launchDate may be nil for direct CLI launches. Snapshot already running
    // copies before loading WebKit and leave later requests alone.
    let previous:[NSRunningApplication] = {
        let me=NSRunningApplication.current
        guard let id=me.bundleIdentifier, let url=me.bundleURL else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier:id).filter {
            $0.processIdentifier != me.processIdentifier && $0.bundleURL == url
        }
    }()
    var screen:NSScreen {
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let area=screen.visibleFrame
        let scale = test ? 1 : min(freeform ? 1.0 : 1.1,area.width/(design.width+20),area.height/(design.height+20))
        let size=NSSize(width:round(design.width*scale),height:round(design.height*scale))
        let rect=NSRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
        panel=FieldPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.backgroundColor = .clear
        panel.isOpaque=false
        panel.hasShadow=false
        panel.level = .floating
        panel.hidesOnDeactivate=false
        panel.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary,.transient]
        panel.isReleasedWhenClosed=false
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self,name:"field")
        web=WKWebView(frame:NSRect(origin:.zero,size:size),configuration:config)
        web.setValue(false,forKey:"drawsBackground")
        web.navigationDelegate=self
        panel.contentView=web
        guard let file=Bundle.main.url(forResource:"stage",withExtension:"html"),
              let html=try? String(contentsOf:file,encoding:.utf8) else { fail("Missing stage") }
        web.loadHTMLString(html,baseURL:nil)
        NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
            if event.keyCode==53 || (event.modifierFlags.contains(.command) && [12,13].contains(event.keyCode)) {
                NSApp.terminate(nil)
                return nil
            }
            return event
        }
        if test {
            DispatchQueue.main.asyncAfter(deadline:.now()+20) { fail("Stage test timed out") }
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let local = ["about:blank","about:srcdoc"].contains(action.request.url?.absoluteString ?? "")
        decisionHandler(local && action.navigationType == .other ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView, didFinish navigation:WKNavigation!) {
        let data = try! JSONSerialization.data(withJSONObject:payload)
        let json=String(decoding:data,as:UTF8.self)
        web.evaluateJavaScript("start(\(json),\(test),\(design.width),\(design.height))") { _,error in
            if let error=error { fail(error.localizedDescription) }
            if test { self.capture(0); return }
            // A new answer replaces only our previous panel, once it is ready.
            for app in self.previous where !app.isTerminated { app.terminate() }
            self.panel.makeKeyAndOrderFront(nil)
            self.panel.makeFirstResponder(self.web)
            if ProcessInfo.processInfo.environment["LIGHTFIELD_NOTIFY"]=="1" && self.panel.isVisible {
                FileHandle.standardOutput.write(Data("VISIBLE\n".utf8))
                // Detach from the caller's pipe after the one-shot handshake.
                if let null=FileHandle(forWritingAtPath:"/dev/null") {
                    dup2(null.fileDescriptor,STDOUT_FILENO)
                    dup2(null.fileDescriptor,STDERR_FILENO)
                }
            }
            // Only the demo and legacy layouts have a known feathered contour.
            if freeform { return }
            self.timer=Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { _ in
                if NSEvent.pressedMouseButtons != 0 { return }
                let p=self.panel.mouseLocationOutsideOfEventStream
                let dx = (p.x/self.panel.frame.width-0.5)*2
                let dy = (p.y/self.panel.frame.height-0.5)*2
                let x=abs(dx)/(self.compact ? 0.89 : 1.0)
                let y=abs(dy)/(self.compact ? 0.58 : 1.0)
                self.panel.ignoresMouseEvents = x*x*x+y*y*y > 0.86
            }
        }
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard message.frameInfo.isMainFrame else { return }
        if let r=message.body as? [Double], r.count==4 {
            panel.handle=NSRect(x:r[0],y:r[1],width:r[2],height:r[3])
            return
        }
        guard let action=message.body as? String else { return }
        if action=="close" { NSApp.terminate(nil) }
        if action=="compact" || action=="regular" { compact = action=="compact" }
    }
    func capture(_ n:Int) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
            self.web.evaluateJavaScript("check(\(n))") { result,error in
                if let error=error { fail(error.localizedDescription) }
                guard let status=result as? String else { fail("Missing check") }
                if status=="done" { print("PASS"); NSApp.terminate(nil); return }
                print(status)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                    self.web.takeSnapshot(with:nil) { shot,error in
                        guard let tiff=shot?.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),
                              let png=bitmap.representation(using:.png,properties:[:]) else { fail("No snapshot") }
                        let path="test-\(n).png"
                        do {try png.write(to:URL(fileURLWithPath:path))} catch { fail("Cannot write snapshot") }
                        self.capture(n+1)
                    }
                }
            }
        }
    }
}
let app=NSApplication.shared
let stage=Stage()
app.delegate=stage
app.setActivationPolicy(.accessory)
app.run()
