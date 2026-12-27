import AppKit
import SwiftUI
import Metal
import MetalPerformanceShaders
import simd

// Native port of the material presets, adaptive density and rim math in
// Kubai087/Glasswork 4f0b674, playground.js, adapt.js and refract.js.
// Copyright (c) 2026 Kubai087, MIT. See Resources/Glasswork-LICENSE.txt.
// All inputs here are local: a generated test pattern or an image returned by
// NSWorkspace. No screenshots, screen-recording permission or display loop.
struct DockOptics: Equatable {
    var rim: Float = 40
    var edge: Float = 1.1
    var exponent: Float = 2.6
    var split: Float = 0.15
    var thin:Float
    var dense:Float
    var saturation:Float
    var blur:Float = 2
    var brightness:Float
    var contrast:Float = 1
    var catchLight:Float = 1
    var bevel:Float = 1
    let dark:Bool

    init?(_ theme:DockTheme,dark:Bool) {
        self.dark = dark
        thin = dark ? 0.16:0.06
        dense = dark ? 0.38:0.22
        brightness = dark ? 0.8:1.06
        saturation = dark ? 1.6:1.8
        switch theme {
        case .aurora: break
        case .clear: thin = 0; dense = 0
        case .frost:
            thin = dark ? 0.24:0.42;dense = dark ? 0.48:0.68
            blur = 30; edge = 0; split = 0
            saturation = dark ? 1.5:1.7; contrast = dark ? 0.82:0.6
            brightness = dark ? 0.7:1.18
            bevel = 0.4
        case .prism:
            rim = 64; edge = 1.6; exponent = 2; split = 0.24; catchLight = 1.4; bevel = 1.8
        case .spectrum:
            split = 0.22
            thin = dark ? 0.12:0.03; dense = dark ? 0.30:0.14
            saturation = dark ? 2.2:2.4
        default: return nil
        }
    }

    func adapt(_ data:UnsafePointer<UInt8>,_ w:Int,_ h:Int) -> (alpha:Float,keep:Float) {
        var grid:[(Float,Float)] = []
        for j in 0..<3 {
            for i in 0..<5 {
                let x = w*(i*2+1)/10, y = h*(j*2+1)/6
                let p = data.advanced(by:(y*w+x)*4)
                let v = SIMD3(Float(p[0]),Float(p[1]),Float(p[2]))/255
                let l = simd_dot(v,SIMD3(0.2126,0.7152,0.0722))
                grid.append((l,v.max()-v.min()))
            }
        }
        grid.sort { $0.0 < $1.0 }
        let (light,chroma) = grid[7]
        let texture = grid[14].0-grid[0].0
        let x = min(1,max(0,dark ? (light-0.12)/0.40:(0.8-light)/0.35))
        let density = min(1,x*x*(3-2*x)*0.55+texture*0.70+chroma*0.30)
        return (thin+(dense-thin)*density,max(0.45,1-chroma*0.75))
    }
}

struct DockBackdrop:Equatable {
    var file:URL?
    var desktop:CGRect
    var region:CGRect
    var scale:CGFloat
    var sample:Bool = false
    var sampleTray:CGRect?
    struct Join:Equatable {
        let tray,card:CGRect
    }
    var join:Join?

    @MainActor static func desktop(_ screen:NSScreen,_ region:CGRect) -> Self? {
        guard let url = NSWorkspace.shared.desktopImageURL(for:screen),url.isFileURL,
              !["mov","mp4","m4v"].contains(url.pathExtension.lowercased()) else { return nil }
        return Self(file:url,desktop:screen.frame,region:region,scale:screen.backingScaleFactor)
    }
    static let swatch = Self(file:nil,desktop:CGRect(x:0,y:0,width:194,height:74),
                             region:CGRect(x:48.5,y:8,width:97,height:39),scale:2,sample:true)
    /// Use a common wallpaper for the sample Dock and the card above it.
    /// The high-contrast stripes are reserved for the small material picker.
    static let stripSample:Self = {
        let tray = CGRect(x:48.5,y:8,width:485,height:50)
        return .preview(tray,above:tray)
    }()
    static func preview(_ region:CGRect,above tray:CGRect) -> Self {
        Self(file:nil,desktop:swatch.desktop,region:region,scale:2,sample:true,sampleTray:tray)
    }
}

enum DockLensSource:Equatable {
    case backdrop(DockBackdrop)
    case panel(CGRect,tray:CGRect? = nil)
    case flyout(tray:CGRect,card:CGRect,region:CGRect)
    case joined(tray:CGRect,card:CGRect,preview:Bool)

    var sample:Bool {
        if case let .backdrop(value) = self { return value.sample }
        if case let .joined(_,_,preview) = self { return preview }
        return false
    }

    var swatch:Bool {
        if case let .backdrop(value) = self { return value == .swatch }
        return false
    }

    /// Called only by the lens task when its final destination changes.
    @MainActor func resolve() -> DockBackdrop? {
        switch self {
        case .backdrop(let value): return value
        case let .flyout(tray,card,region):
            // The tray supplies geometry, never a photograph of the desktop.
            guard !tray.isEmpty,!card.isEmpty,!region.isEmpty,tray.intersects(card),
                  var value = DockLensSource.panel(region).resolve() else { return nil }
            value.join = DockBackdrop.Join(tray:tray,card:card)
            return value
        case let .joined(tray,card,preview):
            guard preview,!tray.isEmpty,!card.isEmpty else { return nil }
            var value = DockBackdrop.preview(tray.union(card),above:tray)
            value.join = DockBackdrop.Join(tray:tray,card:card)
            return value
        case .panel(let frame,_):
            // A wallpaper image can be entirely obscured by another window.
            // AppKit supplies the live backdrop. Metal only adds edge light.
            guard !frame.isEmpty else { return nil }
            let point = CGPoint(x:frame.midX,y:frame.midY)
            let scale = NSScreen.screens.first(where:{ $0.frame.contains(point) })?.backingScaleFactor ?? 2
            return DockBackdrop(file:nil,desktop:frame,region:frame,scale:scale)
        }
    }
}

/// Only computes when the background, tile span, theme or screen changes. The
/// texture never leaves the process. A single serial worker owns the pipeline.
actor DockRefraction {
    static let shared = DockRefraction()
    private let device:MTLDevice?
    private var pipeline:MTLComputePipelineState?
    private var queue:MTLCommandQueue?
    private let cache = NSCache<NSObject,CGImage>()
    private let flyouts = NSCache<NSObject,CGImage>()
    private var source: (URL,Date,CGImage)?
    // The actor can run another request while Metal works. Admit only one
    // cache miss at a time to bound texture memory and share the result.
    private var drawing = false
    private var waiting: [CheckedContinuation<Void,Never>] = []
    private var generation: UInt = 0
    private func finished() {
        if waiting.isEmpty { drawing = false }
        else { waiting.removeFirst().resume() }
    }
    init() {
        device = MTLCreateSystemDefaultDevice()
        cache.totalCostLimit = 14*1024*1024
        cache.countLimit = 24
        flyouts.totalCostLimit = 12*1024*1024
        flyouts.countLimit = 8
    }
    private func setup() -> Bool {
        if pipeline != nil { return true }
        guard let device,let library = try? device.makeLibrary(source:Self.metal,options:nil),
              let function = library.makeFunction(name:"notchlyGlass"),
              let p = try? device.makeComputePipelineState(function:function),let q = device.makeCommandQueue() else { return false }
        pipeline = p;queue = q
        return true
    }
    func render(_ theme:DockTheme,underlay:DockBackdrop,dark:Bool,corner:CGFloat) async -> CGImage? {
        guard let m = DockOptics(theme,dark:dark),!Task.isCancelled,setup(),let device,let pipeline,let queue else { return nil }
        let region = underlay.region
        let scale = min(2,max(1,underlay.scale))
        let width = Int((region.width*scale).rounded()), height = Int((region.height*scale).rounded())
        guard width > 0,height > 0,width <= 10000,height <= 10000,width*height <= 3000000 else { return nil }
        let rimOnly = !underlay.sample && (underlay.join != nil || underlay.file == nil)
        let thickness = Float(min(region.width,region.height))
        let unit = min(1,thickness/72)
        let edge = max(4,min(m.rim*unit,thickness/2.1))
        var args:[SIMD4<Float>] = [
            SIMD4(Float(width),Float(height),Float(corner*scale),Float(scale)),
            SIMD4(edge*Float(scale),m.edge,m.exponent,m.split),
            SIMD4(0,m.saturation,m.contrast,m.brightness),
            SIMD4(m.dark ? 1:0,0,1,m.catchLight),
            SIMD4(m.bevel,0,0,rimOnly ? 1:0)
        ]
        if let join = underlay.join {
            // Texture rows run down from the top. Project screen coordinates
            // onto axes along the tray and out from its contact with the card.
            let tray = join.tray, card = join.card
            let overlap = tray.intersection(card)
            let side = overlap.width < overlap.height
            let sign:CGFloat = side ? (card.midX > tray.midX ? 1:-1):-1
            let width = side ? tray.height:tray.width, depth = side ? tray.width:tray.height
            let span = side ? card.height:card.width, height = side ? card.width:card.height
            let center = side ? tray.midY-card.midY:card.midX-tray.midX
            let x = tray.midX-region.minX+(side ? sign*depth/2:0)
            let y = region.maxY-tray.midY-(side ? 0:depth/2)
            args[4].y = side ? Float(sign):0
            args[4].z = underlay.sample ? 1:2
            args.append(SIMD4<Float>(Float(x*scale),Float(y*scale),Float(width*scale/2),Float(depth*scale)))
            let rise = height - (side ? overlap.width:overlap.height)
            args.append(SIMD4<Float>(Float(center*scale),Float(span*scale/2),Float(rise*scale),
                                     Float(min(26,height*0.49,span*0.45)*scale)))
        }
        let key:NSObject
        let time:Date
        if rimOnly {
            time = .distantPast
            // No wallpaper input. A translated panel with the same uniforms
            // has exactly the same rim, including its contact with the tray.
            key = args.withUnsafeBytes { NSData(bytes:$0.baseAddress,length:$0.count) }
        } else {
            time = underlay.file.flatMap { try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate } ?? .distantPast
            key = "\(theme.id) \(underlay) \(dark) \(time.timeIntervalSinceReferenceDate) \(corner)" as NSString
        }
        let images = rimOnly ? flyouts:cache
        if let result = images.object(forKey:key) { return result }
        let epoch = generation
        if drawing {
            await withCheckedContinuation { waiting.append($0) }
        }
        drawing = true
        defer { finished() }
        guard !Task.isCancelled,epoch == generation else { return nil }
        if let result = images.object(forKey:key) { return result }
        let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
        guard let c = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:4*width,
                                space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let data = c.data else { return nil }
        c.scaleBy(x:scale,y:scale)
        if underlay.sample,let tray = underlay.sampleTray {
            guard tray.width > 0,tray.height > 0 else { return nil }
            let wallpaper = CGGradient(colorsSpace:rgb,colors:[
                CGColor(red:0.72,green:0.42,blue:0.49,alpha:1),
                CGColor(red:0.42,green:0.32,blue:0.51,alpha:1),
                CGColor(red:0.22,green:0.23,blue:0.40,alpha:1),
                CGColor(red:0.36,green:0.38,blue:0.57,alpha:1)
            ] as CFArray,locations:nil)!
            c.translateBy(x:-region.minX,y:-region.minY)
            c.drawLinearGradient(wallpaper,start:.init(x:tray.minX,y:tray.maxY+tray.height*1.5),
                                 end:.init(x:tray.maxX,y:tray.minY),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        } else if underlay.sample {
            c.scaleBy(x:region.width/DockBackdrop.swatch.region.width,y:region.height/DockBackdrop.swatch.region.height)
            c.translateBy(x:-region.minX,y:-region.minY)
            let gradient = CGGradient(colorsSpace:rgb,colors:[
                CGColor(red:0.32,green:0.36,blue:0.56,alpha:1),
                CGColor(red:0.63,green:0.46,blue:0.53,alpha:1)
            ] as CFArray,locations:nil)!
            c.drawLinearGradient(gradient,start:.init(x:0,y:74),end:.zero,options:[])
            for i in 0..<7 {
                c.setFillColor(CGColor(gray:0.96,alpha:0.82));c.fill(.init(x:30.5+CGFloat(i)*20,y:0,width:3,height:74))
                c.setFillColor(CGColor(gray:0.04,alpha:0.56));c.fill(.init(x:30.5+CGFloat(i)*20+10,y:0,width:3,height:74))
            }
        } else if !rimOnly {
            guard let file = underlay.file,let image = wallpaper(file,time) else { return nil }
            let d = underlay.desktop
            let k = max(d.width/CGFloat(image.width),d.height/CGFloat(image.height))
            let w = CGFloat(image.width)*k,h = CGFloat(image.height)*k
            c.interpolationQuality = .high
            c.draw(image,in:CGRect(x:d.midX-region.minX-w/2,y:d.midY-region.minY-h/2,width:w,height:h))
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:width,height:height,mipmapped:false)
        descriptor.usage = [.shaderRead,.shaderWrite]
        descriptor.storageMode = device.hasUnifiedMemory ? .shared:.managed
        guard !Task.isCancelled,let output = device.makeTexture(descriptor:descriptor),
              let job = queue.makeCommandBuffer() else { return nil }
        // The rim branch never samples the input. Bind a minimal texture to
        // satisfy the Metal kernel without uploading a panel-sized bitmap.
        if rimOnly { descriptor.width = 1; descriptor.height = 1 }
        guard let input = device.makeTexture(descriptor:descriptor) else { return nil }
        let box = MTLRegionMake2D(0,0,width,height)
        if !rimOnly { input.replace(region:box,mipmapLevel:0,withBytes:data,bytesPerRow:width*4) }
        // Blur once before dispersing the channels. A multisample kernel in
        // the rim pass produces aliasing, especially on thin vertical strokes.
        let sigma = rimOnly ? 0:m.blur * Float(scale) * min(1.15, thickness / 41)
        var texture = input
        if sigma >= 0.6, MPSSupportsMTLDevice(device),let blurred = device.makeTexture(descriptor:descriptor) {
            let gaussian = MPSImageGaussianBlur(device:device,sigma:sigma)
            gaussian.edgeMode = .clamp
            gaussian.encode(commandBuffer:job,sourceTexture:input,destinationTexture:blurred)
            texture = blurred
        }
        guard let encoder = job.makeComputeCommandEncoder() else { return nil }
        let density = rimOnly ? (alpha:Float(0),keep:Float(1)):m.adapt(data.assumingMemoryBound(to:UInt8.self),width,height)
        args[2].x = texture === input ? sigma:0
        args[3].y = density.alpha
        args[3].z = density.keep
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture,index:0);encoder.setTexture(output,index:1)
        args.withUnsafeBytes { encoder.setBytes($0.baseAddress!,length:$0.count,index:0) }
        let x = pipeline.threadExecutionWidth,y = max(1,min(8,pipeline.maxTotalThreadsPerThreadgroup/x))
        encoder.dispatchThreadgroups(MTLSize(width:(width+x-1)/x,height:(height+y-1)/y,depth:1),
                                     threadsPerThreadgroup:MTLSize(width:x,height:y,depth:1))
        encoder.endEncoding()
        if !device.hasUnifiedMemory,let sync = job.makeBlitCommandEncoder() {
            sync.synchronize(resource:output);sync.endEncoding()
        }
        // A completion handler also runs for failed buffers. Keep the context
        // and output alive here, and do the readback back on this actor.
        await withCheckedContinuation { (done:CheckedContinuation<Void,Never>) in
            job.addCompletedHandler { _ in done.resume() }
            job.commit()
        }
        guard job.status == .completed,!Task.isCancelled,epoch == generation else { return nil }
        output.getBytes(data,bytesPerRow:width*4,from:box,mipmapLevel:0)
        guard let image = c.makeImage() else { return nil }
        images.setObject(image,forKey:key,cost:width*height*4)
        return image
    }
    private func wallpaper(_ url:URL,_ time:Date) -> CGImage? {
        if let source,source.0 == url && source.1 == time { return source.2 }
        guard let s = CGImageSourceCreateWithURL(url as CFURL,nil),
              let img = CGImageSourceCreateThumbnailAtIndex(s,0,[
                kCGImageSourceThumbnailMaxPixelSize:3072,kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true
              ] as CFDictionary) else { return nil }
        source = (url,time,img)
        return img
    }
    func clear() { generation &+= 1;source = nil;cache.removeAllObjects();flyouts.removeAllObjects() }

    private static let metal = """
    #include <metal_stdlib>
    using namespace metal;
    float contour(float2 q, float2 halfSize, float radius) {
        float2 s = abs(q) - halfSize + radius;
        return length(max(s, 0.0f)) + min(0.0f, max(s.x,s.y)) - radius;
    }
    float lensDistance(float2 px, constant float4 *p) {
        float r = p[0].z;
        if (p[4].z == 0.0f) {
            float2 halfSize = p[0].xy*0.5f;
            return contour(px-halfSize,halfSize,min(r,min(halfSize.x,halfSize.y)));
        }
        float4 bar = p[5], card = p[6];
        float2 q = px-bar.xy;
        q = p[4].y == 0.0f ? float2(q.x,-q.y) : float2(q.y,q.x*p[4].y);
        if (p[4].z == 2.0f) {
            // Match DockShoulder, including the convex return at a tray end.
            // A closed rounded rectangle puts a second arc inside that return.
            float dx = q.x-card.x;
            float x = abs(dx)-card.y;
            float inset = min(14.0f*p[0].w,bar.z*0.2f);
            float room = bar.z-inset-card.y-sign(dx)*card.x;
            float bend = clamp(room,-card.w,min(card.w,19.0f*p[0].w));
            if (q.y < abs(bend)) {
                float2 d = float2(x-bend,q.y-abs(bend));
                if (bend > 0.0f) return bend-length(min(d,0.0f));
                return d.x > 0.0f ? length(d)+bend : d.x-q.y;
            }
            float2 d = float2(x,q.y-card.z)+card.w;
            return length(max(d,0.0f))+min(max(d.x,d.y),0.0f)-card.w;
        }
        float2 railHalf = float2(bar.z,bar.w*0.5f);
        r = min(r,min(railHalf.x,railHalf.y));
        float rail = contour(q+float2(0,railHalf.y),railHalf,r);
        float2 faceHalf = float2(card.y,card.z*0.5f);
        float face = contour(q-float2(card.x,faceHalf.y),faceHalf,min(card.w,faceHalf.y));
        // Merely taking min(rail,face) leaves a second bevel on their
        // coincident edges. Fill the neck up to the two concave shoulders.
        float2 sides = float2(card.x-card.y,-card.x-card.y);
        float2 limits = max(sides,float2(r-bar.z));
        float2 bends = min(max(sides+bar.z-r,0.0f),min(19.0f*p[0].w,faceHalf.y));
        float2 dx = limits-float2(q.x,-q.x);
        float2 dy = float2(q.y);
        float2 a = max(bends-dx,0.0f), b = max(bends-dy,0.0f);
        float2 neck = bends-sqrt(a*a+b*b)+max(min(dx,dy)-bends,0.0f);
        float depth = max(-q.y-railHalf.y,q.y-faceHalf.y);
        return min(min(rail,face),max(depth,max(neck.x,neck.y)));
    }
    float3 lightAt(texture2d<float,access::sample> tex, float2 at, float radius) {
        constexpr sampler bilinear(coord::pixel, address::clamp_to_edge, filter::linear);
        float3 value = tex.sample(bilinear,at).rgb;
        if (radius < 0.60f) return value;
        float mass = 1.0f;
        for (int i=0;i<12;++i) {
            float t = (float(i)+0.5f)/12.0f;
            float len = 2.2f * sqrt(t);
            float phi = float(i)*2.39996f;
            float weight = exp(-0.5f*len*len);
            value += tex.sample(bilinear,at+radius*len*float2(cos(phi),sin(phi))).rgb*weight;
            mass += weight;
        }
        return value/mass;
    }
    kernel void notchlyGlass(texture2d<float,access::sample> input [[texture(0)]],
                             texture2d<float,access::write> output [[texture(1)]],
                             constant float4 *p [[buffer(0)]],uint2 id [[thread_position_in_grid]]) {
        if(any(id>=uint2(p[0].xy))) return;
        float2 px = float2(id)+0.5f, halfSize = p[0].xy*0.5f;
        float2 q = px-halfSize;
        float r = min(p[0].z,min(halfSize.x,halfSize.y));
        bool joined = p[4].z != 0.0f;
        bool rimOnly = p[4].w != 0.0f;
        float sd = r > 0.0f ? lensDistance(px,p) : -1000.0f;
        if(!joined && sd>1.0f){output.write(float4(0),id);return;}
        // Past 24 points the strongest inner glint rounds to zero in RGBA8.
        // Skip the four distance samples for the normal in transparent areas.
        if (rimOnly && (sd < -24.0f*p[0].w || sd > p[0].w)) {
            output.write(float4(0),id); return;
        }
        float2 ex = float2(0.5f,0.0f),ey=ex.yx;
        float2 g = float2(lensDistance(px+ex,p)-lensDistance(px-ex,p),
                          lensDistance(px+ey,p)-lensDistance(px-ey,p));
        float2 inward = -g/max(length(g),0.00001f);
        float catchLight = dot(inward,normalize(float2(-0.72f,1.0f)));
        float glint = (max(0.0f,catchLight)+0.62f*max(0.0f,-catchLight))*p[3].w;
        float hair = exp(-abs(sd+0.85f)*1.37f);
        float inside = exp(min(sd,0.0f)/(p[0].w*3.2f));
        float highlight = saturate(hair*(0.09f+glint*0.82f)+inside*glint*0.30f*p[4].x);
        if (rimOnly) {
            // Premultiplied white at the contour. Leave the body transparent
            // so native glass can refract the windows directly behind it.
            float alpha = highlight*(1.0f-smoothstep(0.0f,p[0].w,sd));
            output.write(float4(alpha),id);
            return;
        }
        // Hide the medial-axis cusp where two sides of the SDF meet.
        float band = min(r,p[1].x);
        float remaining = saturate(1.0f+sd/max(1.0f,band));
        float range = band*p[1].y*powr(remaining,p[1].z);
        float2 middle = px+inward*range;
        float3 col = lightAt(input,middle,p[2].x);
        if (p[1].w>0.0f) {
            // The thin film disperses high-contrast details along the broad
            // face as well as at its curved rim. Preserve neutral flat areas.
            float2 axis = halfSize.x >= halfSize.y ? float2(1,0) : float2(0,1);
            float dispersion = 0.40f + 0.55f*powr(abs(dot(q/halfSize,axis.yx)),1.6f);
            float2 split = (inward*range*0.5f+axis*dispersion*p[1].x)*p[1].w;
            col.r = lightAt(input,middle+split,p[2].x).r;
            col.b = lightAt(input,middle-split,p[2].x).b;
        }
        float3 luma = float3(0.213f,0.715f,0.072f);
        col = mix(float3(dot(col,luma)),col,p[2].y);
        col = ((col-0.5f)*p[2].z+0.5f)*p[2].w;
        col = mix(float3(dot(col,luma)),col,p[3].z);
        float3 tint = p[3].x>0.0f ? float3(30,30,34)/255.0f : float3(1);
        col = mix(col,tint,p[3].y);
        col = mix(col,float3(1),highlight);
        float alpha = joined ? 1.0f:saturate(0.5f-sd);
        output.write(float4(saturate(col)*alpha,alpha),id);
    }
    """
}

/// Magnification consumes space independently at each end. Keep the middle
/// in screen coordinates, including the entire join. Only two short bands
/// behind the end icons can stretch. Both halves reuse the same CGImage.
struct DockLensSpan:Equatable {
    let vertical:Bool
    let length,before,after:CGFloat

    init(_ source:CGRect,painting target:CGRect,vertical:Bool) {
        self.vertical = vertical
        length = vertical ? source.height:source.width
        before = vertical ? target.maxY-source.maxY:source.minX-target.minX
        after = vertical ? source.minY-target.minY:target.maxX-source.maxX
    }

    @ViewBuilder func draw(_ texture:CGImage,radius:CGFloat) -> some View {
        let band = min(length*0.32,max(32,radius*2))
        if length > 4, min(before,after) > -band/2, before != 0 || after != 0 {
            let scale = CGFloat(vertical ? texture.height:texture.width)/length
            let image = Image(decorative:texture,scale:scale)
            let cap = min(radius,band*0.45), fixed = length-band
            let mid = (length*scale/2).rounded()/scale
            if vertical {
                VStack(spacing:0) {
                    image.resizable(capInsets:EdgeInsets(top:cap,leading:0,bottom:fixed,trailing:0))
                        .frame(height:length+before).frame(height:mid+before,alignment:.top).clipped()
                    image.resizable(capInsets:EdgeInsets(top:fixed,leading:0,bottom:cap,trailing:0))
                        .frame(height:length+after).frame(height:length-mid+after,alignment:.bottom).clipped()
                }
            } else {
                HStack(spacing:0) {
                    image.resizable(capInsets:EdgeInsets(top:0,leading:cap,bottom:0,trailing:fixed))
                        .frame(width:length+before).frame(width:mid+before,alignment:.leading).clipped()
                    image.resizable(capInsets:EdgeInsets(top:0,leading:fixed,bottom:0,trailing:cap))
                        .frame(width:length+after).frame(width:length-mid+after,alignment:.trailing).clipped()
                }.environment(\.layoutDirection,.leftToRight)
            }
        } else {
            Image(decorative:texture,scale:1).resizable().interpolation(.high)
        }
    }
}

/// Share the Dock's tint without copying the wallpaper into a popup.
/// The system lens refracts moving windows behind the film.
@MainActor @Observable
final class DockGlassTone {
    static let shared = DockGlassTone()
    private struct Tone {
        let tray:CGRect
        let theme:DockTheme
        let dark:Bool
        let color:Color
    }
    private var tones:[Tone] = []

    func color(_ tray:CGRect,_ theme:DockTheme,_ dark:Bool) -> Color {
        tones.first { $0.tray == tray && $0.theme == theme && $0.dark == dark }?.color ?? .clear
    }

    func store(_ image:CGImage,for tray:CGRect,_ theme:DockTheme,_ dark:Bool) {
        // These are the sRGB RGBA8 pixels written by DockRefraction.
        // Sample well inside the bevel. Shrinking the whole image to one
        // pixel mixes in the white highlight and changes the glass color.
        guard image.bitsPerPixel == 32,let data = image.dataProvider?.data,
              let pixels = CFDataGetBytePtr(data) else { return }
        var rgb = SIMD3<Double>.zero
        for i in 0..<15 {
            let f = Double(i+3)/20
            let x = Int(Double(image.width)*(image.width > image.height ? f:0.5))
            let y = Int(Double(image.height)*(image.width > image.height ? 0.5:f))
            let pixel = pixels + y*image.bytesPerRow + 4*x
            rgb += SIMD3(Double(pixel[0]),Double(pixel[1]),Double(pixel[2]))
        }
        rgb /= 15*255
        let color = Color(.sRGB,red:rgb.x,green:rgb.y,blue:rgb.z)
        tones.removeAll { $0.tray == tray }
        tones.insert(Tone(tray:tray,theme:theme,dark:dark,color:color),at:0)
        if tones.count > 12 { tones.removeLast() }
    }
}

struct DockLensView:View {
    let theme:DockTheme
    let source:DockLensSource
    let radius:CGFloat
    var span:DockLensSpan?
    @Environment(\.colorScheme) var scheme
    static let coverage = 0.72
    @State private var texture:(Request,CGImage)?
    private struct Request:Equatable {
        let theme:DockTheme
        let source:DockLensSource
        let dark:Bool
        let radius:CGFloat
    }
    var body:some View {
        let r = Request(theme:theme,source:source,dark:scheme == .dark,radius:radius)
        ZStack {
            if case let .flyout(tray,card,region) = source {
                DockGlassTone.shared.color(tray,theme,r.dark)
                if let texture,texture.0 == r {
                    Image(decorative:texture.1,scale:1).resizable().interpolation(.high)
                        .mask {
                            GeometryReader { proxy in
                                contactFade(tray:tray,card:card,region:region,size:proxy.size)
                            }
                        }
                }
            } else {
                if case .panel(_,let tray) = source {
                    if let tray {
                        DockGlassTone.shared.color(tray,theme,r.dark)
                    } else {
                        Color.black.opacity(0.42)
                    }
                }
                if let texture,texture.0 == r {
                    if let span { span.draw(texture.1,radius:radius) }
                    else { Image(decorative:texture.1,scale:1).resizable().interpolation(.high) }
                }
            }
        }
        .task(id:r) {
            guard let backdrop = r.source.resolve(),
                  let next = await DockRefraction.shared.render(r.theme,underlay:backdrop,dark:r.dark,corner:r.radius),
                  !Task.isCancelled else { return }
            if case let .backdrop(base) = r.source, !base.sample {
                DockGlassTone.shared.store(next,for:base.region,r.theme,r.dark)
            }
            texture = (r,next)
        }
    }

    /// The unchanged tray has a narrow, flat tint under the opening. Meet
    /// that tint only at the foot of the flyout, in screen coordinates.
    private func contactFade(tray:CGRect,card:CGRect,region:CGRect,size:CGSize) -> LinearGradient {
        let overlap = tray.intersection(card)
        let side = overlap.width < overlap.height
        let left = card.midX > tray.midX
        let depth = max(1,side ? size.width:size.height)
        // The face scales during motion but a shoulder keeps its radius.
        // Fade the compressed specular edge before it can cross the curve.
        let full = max(1,side ? region.width:region.height)
        let lift = 19*max(0,1-depth/full)
        let end = max(0,1-((side ? overlap.width:overlap.height)+lift)/depth)
        return LinearGradient(stops:[
            .init(color:.white,location:max(0,end-14/depth)),
            .init(color:.clear,location:end)
        ],startPoint:side ? (left ? .trailing:.leading):.top,
          endPoint:side ? (left ? .leading:.trailing):.bottom)
    }
}
