import SwiftUI
import CoreLocation
import MetalKit

private final class RoadCanvas:MTKView {
    var renderer:RoadRenderer?
    private var position=CGPoint.zero
    private var scale:CGFloat=0
    func move(to p:CGPoint,zoom:CGFloat,force:Bool=false) {
        if !force && p==position && scale==zoom {return}
        position=p;scale=zoom;setNeedsDisplay()
    }
    override func draw(_ rect:CGRect) {
        guard let renderer,scale>0,bounds.width>0,bounds.height>0,
              let cmd=renderer.queue.makeCommandBuffer(),
              let pass=currentRenderPassDescriptor,let target=currentDrawable,
              let encoder=cmd.makeRenderCommandEncoder(descriptor:pass) else{return}
        renderer.encode(encoder,center:position,zoom:scale,size:bounds.size,density:drawableSize.width/bounds.width)
        encoder.endEncoding()
        cmd.present(target)
        cmd.commit()
    }
}

private struct MapFrame {
    let center:XY
    let scale:CGFloat
    let size:CGSize
    func covers(_ p:XY,_ zoom:CGFloat,_ view:CGSize)->Bool {
        let ratio=zoom/scale
        return (0.8...1.24).contains(ratio) &&
            CGFloat(abs(center.x-p.x))*scale+view.width/(2*ratio)<size.width*0.40 &&
            CGFloat(abs(center.y-p.y))*scale+view.height/(2*ratio)<size.height*0.40
    }
    func draw(_ index:MapIndex,route:[XY],density:CGFloat)->UIImage {
        let part=index.visible(center,halfWidth:Int(ceil(size.width/(2*scale))),
                               halfHeight:Int(ceil(size.height/(2*scale))),scale:Double(scale),labels:false)
        let format=UIGraphicsImageRendererFormat()
        format.scale=min(2,density)
        format.opaque=true
        format.preferredRange = .standard
        let rect=CGRect(origin:.zero,size:size)
        func project(_ p:XY)->CGPoint {
            CGPoint(x:rect.midX+CGFloat(p.x-center.x)*scale,y:rect.midY-CGFloat(p.y-center.y)*scale)
        }
        return UIGraphicsImageRenderer(size:size,format:format).image{ renderer in
            let ctx=renderer.cgContext
            ctx.setFillColor(UIColor(red:0.09,green:0.12,blue:0.16,alpha:1).cgColor)
            ctx.fill(rect)
            ctx.setLineCap(.round);ctx.setLineJoin(.round)
            let paths=(0..<4).map{_ in CGMutablePath()}
            for e in part.roads {
                let path=paths[min(Int(e.kind),3)]
                path.move(to:project(index.points[Int(e.a)]))
                path.addLine(to:project(index.points[Int(e.b)]))
            }
            for i in paths.indices.reversed(){
                ctx.setStrokeColor(UIColor(white:[0.63,0.55,0.41,0.27][i],alpha:1).cgColor)
                ctx.setLineWidth([2.6,2.1,1.5,1.1][i]*(scale<0.04 ? 0.57:1))
                ctx.addPath(paths[i]);ctx.strokePath()
            }
            if let start=route.first {
                let line=CGMutablePath()
                line.addLines(between:route.map(project))
                for (color,width) in [(UIColor.white,8.0),(UIColor.systemBlue,5.0)] {
                    ctx.setStrokeColor(color.cgColor);ctx.setLineWidth(width);ctx.addPath(line);ctx.strokePath()
                }
                let pt=project(start)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in:CGRect(x:pt.x-6,y:pt.y-6,width:12,height:12))
            }
        }
    }
}

// Keep glyphs at display resolution. The road image can be several frames
// behind the pinch gesture, so never derive the label transform from it.
private final class MapLabels:UIView {
    private var anchors=[XY]()
    private var pool=[UILabel]()
    private var lastOrigin=CGPoint.zero,lastScale:CGFloat=0
    private var lastRank = -1
    private var lastBounds=CGSize.zero
    private var lastPin:XY?
    private let fonts=[UIFont.systemFont(ofSize:16,weight:.bold),UIFont.systemFont(ofSize:12,weight:.semibold),UIFont.systemFont(ofSize:11)]
    private let colors=[UIColor.white,UIColor(red:0.65,green:0.89,blue:1,alpha:1),UIColor(white:0.82,alpha:1)]
    private var widths=[String:CGFloat]()
    func reset(){
        lastScale=0;anchors.removeAll()
        for label in pool {label.isHidden=true}
    }
    func refresh(index:MapIndex,center:XY,origin:CGPoint,zoom:CGFloat,pin:XY?,force:Bool){
        func project(_ p:XY)->CGPoint {
            CGPoint(x:origin.x+CGFloat(p.x)*zoom,y:origin.y-CGFloat(p.y)*zoom)
        }
        let rank=MapIndex.labelRank(Double(zoom))
        let ratio=lastScale>0 ? zoom/lastScale:0
        let shift=hypot(origin.x-lastOrigin.x*ratio-bounds.midX*(1-ratio),
                        origin.y-lastOrigin.y*ratio-bounds.midY*(1-ratio))
        if force || lastRank != rank || lastBounds != bounds.size || lastPin != pin ||
            abs(1-ratio)>0.045 || shift>42 {
            lastRank=rank;lastBounds=bounds.size;lastScale=zoom;lastOrigin=origin;lastPin=pin
            let area=bounds.insetBy(dx:-90,dy:-90)
            let candidates=index.visible(center,halfWidth:Int(ceil(area.width/(2*zoom))),
                halfHeight:Int(ceil(area.height/(2*zoom))),scale:Double(zoom),roads:false).captions
            var used=Set<String>(),occupied=[CGRect]()
            if let pin {
                let p=project(pin)
                occupied.append(CGRect(x:p.x-15,y:p.y-32,width:30,height:36))
            }
            anchors.removeAll(keepingCapacity:true)
            if widths.count>8192 {widths.removeAll()}
            for c in candidates {
                if used.contains(c.name) {continue}
                let p=project(c.p)
                let style=c.street ? 2:c.priority<=2 ? 0:1
                let key=String(style)+c.name
                let width:CGFloat
                if let cached=widths[key] {width=cached}
                else {
                    width=ceil((c.name as NSString).size(withAttributes:[.font:fonts[style]]).width)+6
                    widths[key]=width
                }
                let height=ceil(fonts[style].lineHeight)+6
                let box=CGRect(x:p.x-width/2,y:p.y-height/2,width:width,height:height)
                guard !occupied.contains(where:{$0.intersects(box)}) else{continue}
                if pool.count==anchors.count {
                    let label=UILabel()
                    label.textAlignment = .center
                    label.layer.shadowColor=UIColor.black.cgColor
                    label.layer.shadowRadius=1.6;label.layer.shadowOpacity=0.95
                    label.layer.shadowOffset = .zero
                    addSubview(label);pool.append(label)
                }
                let label=pool[anchors.count]
                if label.text != c.name {label.text=c.name}
                label.font=fonts[style];label.textColor=colors[style]
                label.bounds=CGRect(origin:.zero,size:box.size)
                label.isHidden=false
                anchors.append(c.p);used.insert(c.name)
                occupied.append(box.insetBy(dx:-7,dy:-6))
            }
            for label in pool.dropFirst(anchors.count) {label.isHidden=true}
        }
        let density=max(1,traitCollection.displayScale)
        for (i,anchor) in anchors.enumerated() {
            let p=project(anchor),label=pool[i]
            label.frame.origin=CGPoint(x:((p.x-label.bounds.midX)*density).rounded()/density,
                                       y:((p.y-label.bounds.midY)*density).rounded()/density)
        }
    }
}

struct SmoothMap:UIViewRepresentable {
    let city:RideCity,center:XY,radius:Int,route:[XY],destination:XY?,fix:CLLocation?
    let moving:(Bool)->Void
    let settled:(XY,Int)->Void
    func makeUIView(context:Context)->MapSurface {MapSurface()}
    func updateUIView(_ view:MapSurface,context:Context){view.apply(self)}
}

// UIKit owns the camera while a gesture or its deceleration is in flight.
// SwiftUI receives only the settled camera. Published GPS/BLE updates don't reset it.
final class MapSurface:UIView,UIScrollViewDelegate {
    private let scroll=UIScrollView(),plane=UIView(),image=UIImageView()
    private let dot=UIView(),pin=UIImageView(image:UIImage(systemName:"mappin.circle.fill"))
    private let labels=MapLabels()
    private let canvas=RoadCanvas(frame:.zero,device:MTLCreateSystemDefaultDevice())
    private let startMarker=UIView()
    private let status=UILabel()
    private let queue=DispatchQueue(label:"EdgeRide.map.draw",qos:.userInitiated)
    private var input:SmoothMap?
    private var index:MapIndex?
    private var shown:MapFrame?
    private var pending:MapFrame?
    private var drawing=false,adjusting=false,interacting=false
    private var lastSize=CGSize.zero
    private var revision=0
    private var ageTimer:Timer?
    private var cameraCenter:XY {
        let p=convert(CGPoint(x:bounds.midX,y:bounds.midY),to:plane)
        return XY(Int(p.x.rounded())-65536,98304-Int(p.y.rounded()))
    }
    private func screen(_ p:XY)->CGPoint {
        plane.convert(CGPoint(x:p.x+65536,y:98304-p.y),to:self)
    }
    init(){
        super.init(frame:.zero)
        clipsToBounds=true
        backgroundColor=UIColor(red:0.09,green:0.12,blue:0.16,alpha:1)
        scroll.delegate=self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator=false;scroll.showsHorizontalScrollIndicator=false
        plane.frame=CGRect(x:0,y:0,width:131072,height:196608)
        scroll.addSubview(plane);scroll.contentSize=plane.bounds.size
        canvas.isPaused=true;canvas.enableSetNeedsDisplay=true
        canvas.clearColor=MTLClearColorMake(0.09,0.12,0.16,1)
        canvas.isUserInteractionEnabled=false;canvas.isHidden=true
        startMarker.frame=CGRect(x:0,y:0,width:12,height:12)
        startMarker.layer.cornerRadius=6;startMarker.backgroundColor = .white
        startMarker.isHidden=true;startMarker.isUserInteractionEnabled=false
        addSubview(image);addSubview(canvas);addSubview(startMarker);addSubview(labels);labels.isUserInteractionEnabled=false;addSubview(scroll)
        dot.bounds=CGRect(x:0,y:0,width:15,height:15)
        dot.layer.cornerRadius=7.5;dot.layer.borderWidth=2;dot.layer.borderColor=UIColor.white.cgColor
        addSubview(dot)
        pin.preferredSymbolConfiguration=UIImage.SymbolConfiguration(pointSize:26,weight:.bold)
        pin.tintColor = .systemRed;pin.sizeToFit();addSubview(pin)
        status.textAlignment = .center;status.textColor = .secondaryLabel
        status.font = .preferredFont(forTextStyle:.footnote);addSubview(status)
        for v in [dot,pin,status] {v.isUserInteractionEnabled=false}
        pin.isHidden=true;dot.isHidden=true
    }
    required init?(coder:NSCoder){fatalError()}
    deinit {ageTimer?.invalidate()}
    override func layoutSubviews(){
        super.layoutSubviews()
        guard bounds.width>0,bounds.height>0,bounds.size != lastSize else{return}
        lastSize=bounds.size
        adjusting=true
        scroll.frame=bounds;status.frame=bounds;labels.frame=bounds;canvas.frame=bounds
        scroll.minimumZoomScale=max(bounds.width,bounds.height)/300000
        scroll.maximumZoomScale=max(bounds.width,bounds.height)/250
        scroll.contentInset=UIEdgeInsets(top:bounds.midY,left:bounds.midX,bottom:bounds.midY,right:bounds.midX)
        adjusting=false
        setCamera()
    }
    func apply(_ value:SmoothMap){
        let old=input
        input=value
        let changed=old?.city != value.city
        if changed || old?.route != value.route || old?.destination != value.destination {
            revision+=1;shown=nil;pending=nil
        }
        if changed {
            labels.reset();index=nil;image.image=nil;status.text="正在载入离线地图…"
            canvas.isHidden=true;canvas.renderer=nil;startMarker.isHidden=true
            let device=canvas.device
            let city=value.city
            queue.async{ [weak self] in
                let graph=city.graph
                let built=graph.map(MapIndex.init)
                let gpu:RoadRenderer?
                if let graph,let device,let library=device.makeDefaultLibrary() {
                    gpu=RoadRenderer(device:device,graph:graph,library:library)
                } else {gpu=nil}
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.input?.city==city else{return}
                    self.index=built
                    self.canvas.renderer=gpu
                    gpu?.setRoute(self.input?.route ?? [])
                    self.canvas.isHidden=gpu==nil
                    self.canvas.setNeedsDisplay()
                    self.status.text=built==nil ? "未找到该地区路网":nil
                    self.updateFrame()
                }
            }
        }
        if old?.route != value.route {
            canvas.renderer?.setRoute(value.route)
            canvas.setNeedsDisplay()
        }
        if old?.fix?.timestamp != value.fix?.timestamp {
            ageTimer?.invalidate()
            if value.fix != nil {
                ageTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in self?.updateDot()}
            }
        }
        if changed || old?.center != value.center || old?.radius != value.radius {
            setCamera()
        }else{updateFrame()}
    }
    private func setCamera(){
        guard let input,lastSize != .zero else{return}
        adjusting=true
        scroll.zoomScale=max(bounds.width,bounds.height)/CGFloat(2*input.radius)
        let p=screen(input.center)
        scroll.contentOffset=CGPoint(x:scroll.contentOffset.x+p.x-bounds.midX,y:scroll.contentOffset.y+p.y-bounds.midY)
        adjusting=false
        updateFrame()
    }
    private func updateDot(){
        guard let input,let fix=input.fix,input.city.contains(fix.coordinate.latitude,fix.coordinate.longitude) else{dot.isHidden=true;return}
        dot.isHidden=false;dot.center=screen(input.city.point(fix.coordinate.latitude,fix.coordinate.longitude))
        switch MarkerPhase.at(age:-fix.timestamp.timeIntervalSinceNow) {
        case .current:dot.backgroundColor = .systemBlue
        case .fading:dot.backgroundColor = .systemTeal
        case .stale:dot.backgroundColor = .gray
        }
    }
    private func updateFrame(forceLabels:Bool=false){
        guard !adjusting,lastSize != .zero,let input else{return}
        let zoom=scroll.zoomScale
        if let shown {
            let p=screen(shown.center)
            let ratio=zoom/shown.scale
            let w=shown.size.width*ratio,h=shown.size.height*ratio
            image.frame=CGRect(x:p.x-w/2,y:p.y-h/2,width:w,height:h)
        }
        updateDot()
        if let target=input.destination {
            let p=screen(target)
            pin.center=CGPoint(x:p.x,y:p.y-pin.bounds.midY);pin.isHidden=false
        } else {pin.isHidden=true}
        guard let index else{return}
        let at=cameraCenter
        labels.refresh(index:index,center:at,origin:screen(XY(0,0)),zoom:zoom,
                       pin:input.destination,force:forceLabels)
        if canvas.renderer != nil {
            let c=convert(CGPoint(x:bounds.midX,y:bounds.midY),to:plane)
            canvas.move(to:CGPoint(x:c.x-65536,y:98304-c.y),zoom:zoom,force:forceLabels)
            if let start=input.route.first {
                startMarker.center=screen(start);startMarker.isHidden=false
            } else {startMarker.isHidden=true}
            return
        }
        if shown?.covers(at,zoom,bounds.size)==true {pending=nil;return}
        pending=MapFrame(center:at,scale:zoom,size:CGSize(width:bounds.width*2,height:bounds.height*2))
        render()
    }
    // Only one draw and one latest pending camera, never a queue of obsolete frames.
    private func render(){
        guard !drawing,let frame=pending,let index,let input else{return}
        pending=nil;drawing=true
        let token=revision,density=traitCollection.displayScale
        queue.async{ [weak self] in
            let result=frame.draw(index,route:input.route,density:density)
            DispatchQueue.main.async { [weak self] in
                guard let self else{return}
                self.drawing=false
                if self.revision==token && self.canvas.renderer==nil {
                    self.shown=frame;self.image.image=result
                }
                self.updateFrame()
            }
        }
    }
    func viewForZooming(in scrollView:UIScrollView)->UIView? {plane}
    func scrollViewDidScroll(_ scrollView:UIScrollView){updateFrame()}
    func scrollViewDidZoom(_ scrollView:UIScrollView){updateFrame()}
    private func begin(){
        guard !adjusting,!interacting else{return}
        interacting=true;input?.moving(true)
    }
    private func finish(){
        guard interacting,!scroll.isDragging,!scroll.isZooming,!scroll.isDecelerating,let input else{return}
        interacting=false
        updateFrame(forceLabels:true)
        let c=input.city,p=cameraCenter,lo=c.point(c.south,c.west),hi=c.point(c.north,c.east)
        let clamped=XY(min(hi.x,max(lo.x,p.x)),min(hi.y,max(lo.y,p.y)))
        let radius=Int((max(bounds.width,bounds.height)/(2*scroll.zoomScale)).rounded())
        input.settled(clamped,radius);input.moving(false)
        if clamped==input.center && radius==input.radius {setCamera()}
    }
    func scrollViewWillBeginDragging(_ scrollView:UIScrollView){begin()}
    func scrollViewWillBeginZooming(_ scrollView:UIScrollView,with view:UIView?){begin()}
    func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){if !decelerate {finish()}}
    func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){finish()}
    func scrollViewDidEndZooming(_ scrollView:UIScrollView,with view:UIView?,atScale scale:CGFloat){finish()}
}
