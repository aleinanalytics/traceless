// Dibuja el icono: un cuadrado de app que se deshace en pixeles.
import AppKit
let lado = 1024
let c = CGContext(data: nil, width: lado, height: lado, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil))
c.setFillColor(color(0x17324D)); c.fillPath()
// Grilla de 8x8: la mitad izquierda entera, la derecha se va vaciando.
let p: CGFloat = 60, x0: CGFloat = 262, y0: CGFloat = 272
let mapa = ["#####.#.", "######..", "#####.##", "######.#", "#####.#.", "######..", "#####..#", "####.#.."]
c.setFillColor(color(0xF4F1EA))
for (f, linea) in mapa.enumerated() {
    for (k, s) in linea.enumerated() where s == "#" {
        let achique: CGFloat = k < 4 ? 0 : CGFloat(k - 3) * 5
        c.fill(CGRect(x: x0 + CGFloat(k) * p + achique, y: y0 + CGFloat(7 - f) * p + achique, width: p - 2 * achique, height: p - 2 * achique))
    }
}
let img = NSBitmapImageRep(cgImage: c.makeImage()!)
try! img.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
