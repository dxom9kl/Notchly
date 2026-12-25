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

    @MainActor static func desktop(_ screen:NSScreen,_ region:CGRect) -> Self? {
        guard let url = NSWorkspace.shared.desktopImageURL(for:screen),url.isFileURL,
              !["mov","mp4","m4v"].contains(url.pathExtension.lowercased()) else { return nil }
        return Self(file:url,desktop:screen.frame,region:region,scale:screen.backingScaleFactor)
    }
    static let swatch = Self(file:nil,desktop:CGRect(x:0,y:0,width:194,height:74),
                             region:CGRect(x:48.5,y:8,width:97,height:39),scale:2,sample:true)
    // Keep the bevel round when a full Dock is shown under a sample card.
    static let stripSample = Self(file:nil,desktop:swatch.desktop,
                                  region:CGRect(x:48.5,y:8,width:485,height:50),scale:2,sample:true)
}

/// Only computes when the background, tile span, theme or screen changes. The
/// texture never leaves the process. A single serial worker owns the pipeline.
actor DockRefraction {
    static let shared = DockRefraction()
    private let device:MTLDevice?
    private var pipeline:MTLComputePipelineState?
    private var queue:MTLCommandQueue?
    private let cache = NSCache<NSString,CGImage>()
    private var source: (URL,Date,CGImage)?
    init() {
        device = MTLCreateSystemDefaultDevice()
        cache.totalCostLimit = 14*1024*1024
        cache.countLimit = 24
    }
    private func setup() -> Bool {
        if pipeline != nil { return true }
        guard let device,let library = try? device.makeLibrary(source:Self.metal,options:nil),
              let function = library.makeFunction(name:"notchlyGlass"),
              let p = try? device.makeComputePipelineState(function:function),let q = device.makeCommandQueue() else { return false }
        pipeline = p;queue = q
        return true
    }
    func render(_ theme:DockTheme,underlay:DockBackdrop,dark:Bool,corner:CGFloat) -> CGImage? {
        guard let m = DockOptics(theme,dark:dark),!Task.isCancelled,setup(),let device,let pipeline,let queue else { return nil }
        let region = underlay.region
        let scale = min(2,max(1,underlay.scale))
        let width = Int((region.width*scale).rounded()), height = Int((region.height*scale).rounded())
        guard width > 0,height > 0,width <= 10000,height <= 10000,width*height <= 3000000 else { return nil }
        let time = underlay.file.flatMap { try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate } ?? .distantPast
        let key = "\(theme.id) \(underlay) \(dark) \(time.timeIntervalSinceReferenceDate) \(corner)" as NSString
        if let result = cache.object(forKey:key) { return result }
        let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
        guard let c = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:4*width,
                                space:rgb,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let data = c.data else { return nil }
        c.scaleBy(x:scale,y:scale)
        if underlay.sample {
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
        } else {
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
        guard !Task.isCancelled,let input = device.makeTexture(descriptor:descriptor),let output = device.makeTexture(descriptor:descriptor),
              let job = queue.makeCommandBuffer() else { return nil }
        let box = MTLRegionMake2D(0,0,width,height)
        input.replace(region:box,mipmapLevel:0,withBytes:data,bytesPerRow:width*4)
        // Blur once before dispersing the channels. A multisample kernel in
        // the rim pass produces aliasing, especially on thin vertical strokes.
        let sigma = m.blur * Float(scale) * min(1.15, Float(min(region.width,region.height)) / 41)
        var texture = input
        if sigma >= 0.6, MPSSupportsMTLDevice(device),let blurred = device.makeTexture(descriptor:descriptor) {
            let gaussian = MPSImageGaussianBlur(device:device,sigma:sigma)
            gaussian.edgeMode = .clamp
            gaussian.encode(commandBuffer:job,sourceTexture:input,destinationTexture:blurred)
            texture = blurred
        }
        guard let encoder = job.makeComputeCommandEncoder() else { return nil }
        let density = m.adapt(data.assumingMemoryBound(to:UInt8.self),width,height)
        let unit = min(1,Float(min(region.width,region.height))/72)
        let edge = max(4,min(m.rim*unit,Float(min(region.width,region.height))/2.1))
        let args:[SIMD4<Float>] = [
            SIMD4(Float(width),Float(height),Float(corner*scale),Float(scale)),
            SIMD4(edge*Float(scale),m.edge,m.exponent,m.split),
            SIMD4(texture === input ? sigma:0,m.saturation,m.contrast,m.brightness),
            SIMD4(m.dark ? 1:0,density.alpha,density.keep,m.catchLight),
            SIMD4(m.bevel,0,0,0)
        ]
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
        job.commit();job.waitUntilCompleted()
        guard job.status == .completed,!Task.isCancelled else { return nil }
        output.getBytes(data,bytesPerRow:width*4,from:box,mipmapLevel:0)
        guard let image = c.makeImage() else { return nil }
        cache.setObject(image,forKey:key,cost:width*height*4)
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
    func clear() { source = nil;cache.removeAllObjects() }

    private static let metal = """
    #include <metal_stdlib>
    using namespace metal;
    float contour(float2 q, float2 halfSize, float radius) {
        float2 s = abs(q) - halfSize + radius;
        return length(max(s, 0.0f)) + min(0.0f, max(s.x,s.y)) - radius;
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
        float sd = contour(q,halfSize,r);
        if(sd>1.0f){output.write(float4(0),id);return;}
        float2 ex = float2(0.5f,0.0f),ey=ex.yx;
        float2 g = float2(contour(q+ex,halfSize,r)-contour(q-ex,halfSize,r),
                          contour(q+ey,halfSize,r)-contour(q-ey,halfSize,r));
        float2 inward = -g/max(length(g),0.00001f);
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
        float catchLight = dot(inward,normalize(float2(-0.72f,1.0f)));
        float glint = (max(0.0f,catchLight)+0.62f*max(0.0f,-catchLight))*p[3].w;
        float hair = exp(-abs(sd+0.85f)*1.37f);
        float inside = exp(min(sd,0.0f)/(p[0].w*3.2f));
        col = mix(col,float3(1),saturate(hair*(0.09f+glint*0.82f)+inside*glint*0.30f*p[4].x));
        float alpha = saturate(0.5f-sd);
        output.write(float4(saturate(col)*alpha,alpha),id);
    }
    """
}

struct DockLensView:View {
    let theme:DockTheme
    let backdrop:DockBackdrop
    let radius:CGFloat
    var opacity:Double = 1
    @Environment(\.colorScheme) var scheme
    @State private var texture:CGImage?
    private struct Request:Equatable {
        let theme:DockTheme
        let backdrop:DockBackdrop
        let dark:Bool
        let radius:CGFloat
    }
    var body:some View {
        let r = Request(theme:theme,backdrop:backdrop,dark:scheme == .dark,radius:radius)
        ZStack {
            if let texture {
                Image(decorative:texture,scale:backdrop.scale).resizable().interpolation(.high).opacity(opacity)
            }
        }
        .task(id:r) {
            let next = await DockRefraction.shared.render(r.theme,underlay:r.backdrop,dark:r.dark,corner:r.radius)
            if !Task.isCancelled { texture = next }
        }
    }
}
