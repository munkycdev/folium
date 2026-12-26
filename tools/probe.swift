import AVFoundation
import ImageIO
import UniformTypeIdentifiers

let images = Set(CGImageSourceCopyTypeIdentifiers() as! [String])
let films = Set(AVURLAsset.audiovisualContentTypes.map(\.identifier))
for id in images.sorted() {
    let type = UTType(id)
    print("IMAGE", id, type?.conforms(to: .rawImage) == true ? "raw" : "-", (type?.tags[.filenameExtension] ?? []).joined(separator: ","))
}
for id in films.sorted() { print("FILM", id, (UTType(id)?.tags[.filenameExtension] ?? []).joined(separator: ",")) }
let wanted = """
jpg jpeg jpe jfif jif heic heif heics hif avif avifs png apng tif tiff gif webp jxl bmp dib psd psb jp2 j2k jpf jpx jpm j2c tga exr hdr pic ico icns pbm pgm ppm pnm svg xcf dds mpo jps pns insp cr jxr wdp hdp \
raf dng nef nrw cr2 cr3 crw arw srf sr2 arq orf ori rw2 rwl raw pef ptx srw x3f 3fr fff iiq cap mos mef mdc kdc dcr k25 dcs mrw erf gpr bay dxo ari braw r3d crm \
mov mp4 m4v qt avi mts m2ts m2t ts mpg mpeg mpe mpv m1v m2v mod tod 3gp 3g2 3gpp vob wmv asf flv mkv webm ogv insv 360 mxf dv hevc mjpg divx
""".split(whereSeparator: \.isWhitespace).map(String.init)
for e in wanted {
    let all = UTType.types(tag: e, tagClass: .filenameExtension, conformingTo: nil).filter { !$0.isDynamic }
    let names = all.map { "\($0.identifier)\(images.contains($0.identifier) ? "+I" : "")\(films.contains($0.identifier) ? "+F" : "")" }
    print("WANT", e, names.joined(separator: " "))
}
