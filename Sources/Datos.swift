import UIKit
import Vision
import CoreImage.CIFilterBuiltins

struct Documento: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var nombre: String { url.lastPathComponent }
    var fecha: Date { (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast }
    var paginas: [URL] {
        let f = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return f.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

enum Filtro: String, CaseIterable {
    case original = "Original", mejorado = "Mejorado", gris = "B/N"
}

final class Almacen: ObservableObject {
    @Published var docs: [Documento] = []
    @Published var error: String?
    private let raiz = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    init() { cargar() }

    func cargar() {
        let f = (try? FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)) ?? []
        docs = f.filter { $0.hasDirectoryPath }.map { Documento(url: $0) }.sorted { $0.fecha > $1.fecha }
    }

    @discardableResult
    func guardar(_ imagenes: [UIImage]) -> Documento? {
        guard !imagenes.isEmpty else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let carpeta = raiz.appendingPathComponent("Escaneo " + df.string(from: Date()))
        do {
            try FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
            for (i, img) in imagenes.enumerated() {
                try img.jpegData(compressionQuality: 0.95)?.write(to: carpeta.appendingPathComponent(String(format: "%03d.jpg", i + 1)))
            }
        } catch { self.error = error.localizedDescription }
        cargar()
        return docs.first { $0.nombre == carpeta.lastPathComponent }
    }

    func renombrar(_ d: Documento, a nuevo: String) {
        let limpio = nuevo.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        guard !limpio.isEmpty, limpio != d.nombre else { return }
        do { try FileManager.default.moveItem(at: d.url, to: raiz.appendingPathComponent(limpio)) }
        catch { self.error = "Revisa que no exista otro documento con ese nombre." }
        cargar()
    }

    func borrar(_ d: Documento) {
        try? FileManager.default.removeItem(at: d.url)
        cargar()
    }
}

let contexto = CIContext()

func aplicar(_ filtro: Filtro, _ img: UIImage) -> UIImage {
    guard filtro != .original, var ci = CIImage(image: img, options: [.applyOrientationProperty: true]) else { return img }
    let mejora = CIFilter.documentEnhancer()
    mejora.inputImage = ci
    mejora.amount = 1
    ci = mejora.outputImage ?? ci
    if filtro == .gris {
        let c = CIFilter.colorControls()
        c.inputImage = ci
        c.saturation = 0
        c.contrast = 1.2
        ci = c.outputImage ?? ci
    }
    guard let cg = contexto.createCGImage(ci, from: ci.extent) else { return img }
    return UIImage(cgImage: cg)
}

// Detecta la hoja en una foto de la galería y corrige la perspectiva
func recortar(_ img: UIImage) -> UIImage {
    guard let ci = CIImage(image: img, options: [.applyOrientationProperty: true]) else { return img }
    let req = VNDetectDocumentSegmentationRequest()
    try? VNImageRequestHandler(ciImage: ci).perform([req])
    guard let r = req.results?.first, r.confidence > 0.6 else { return img }
    let t = ci.extent.size
    func p(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x * t.width, y: q.y * t.height) }
    let f = CIFilter.perspectiveCorrection()
    f.inputImage = ci
    f.topLeft = p(r.topLeft)
    f.topRight = p(r.topRight)
    f.bottomLeft = p(r.bottomLeft)
    f.bottomRight = p(r.bottomRight)
    guard let o = f.outputImage, let cg = contexto.createCGImage(o, from: o.extent) else { return img }
    return UIImage(cgImage: cg)
}
