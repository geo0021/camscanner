import SwiftUI
import VisionKit
import PhotosUI

@main
struct EscanerApp: App {
    var body: some Scene { WindowGroup { Inicio() } }
}

struct Inicio: View {
    @StateObject private var almacen = Almacen()
    @State private var escaneando = false
    @State private var fotos: [PhotosPickerItem] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(almacen.docs) { d in
                    NavigationLink("\(d.nombre) (\(d.paginas.count))", value: d)
                }
                .onDelete { $0.map { almacen.docs[$0] }.forEach(almacen.borrar) }
            }
            .navigationTitle("Escáner")
            .navigationDestination(for: Documento.self) { Detalle(doc: $0) }
            .toolbar {
                PhotosPicker(selection: $fotos, matching: .images) { Image(systemName: "photo.on.rectangle") }
                Button { escaneando = true } label: { Image(systemName: "doc.viewfinder") }
            }
            .fullScreenCover(isPresented: $escaneando) {
                Camara { almacen.guardar($0); escaneando = false }.ignoresSafeArea()
            }
            .onChange(of: fotos) { items in
                guard !items.isEmpty else { return }
                Task { @MainActor in
                    var imagenes: [UIImage] = []
                    for i in items {
                        if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                            imagenes.append(recortar(img))
                        }
                    }
                    almacen.guardar(imagenes)
                    fotos = []
                }
            }
            .alert("No se pudo guardar", isPresented: .constant(almacen.error != nil)) {
                Button("OK") { almacen.error = nil }
            } message: { Text(almacen.error ?? "") }
        }
    }
}

struct Detalle: View {
    let doc: Documento
    @State private var filtro = Filtro.mejorado
    @State private var vistas: [UIImage] = []
    @State private var envio: Envio?

    var body: some View {
        VStack {
            Picker("Filtro", selection: $filtro) {
                ForEach(Filtro.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).padding(.horizontal)
            TabView {
                ForEach(vistas.indices, id: \.self) { i in
                    Image(uiImage: vistas[i]).resizable().scaledToFit().padding()
                }
            }.tabViewStyle(.page(indexDisplayMode: .always))
        }
        .navigationTitle(doc.nombre)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button("Exportar PDF") { pdf() }
                Button("Exportar fotos (JPG)") { envio = Envio(items: vistas) }
            } label: { Image(systemName: "square.and.arrow.up") }
        }
        .task(id: filtro) {
            vistas = doc.paginas.compactMap { UIImage(contentsOfFile: $0.path) }.map { aplicar(filtro, $0) }
        }
        .sheet(item: $envio) { Compartir(items: $0.items) }
    }

    func pdf() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(doc.nombre + ".pdf")
        let carta = CGRect(x: 0, y: 0, width: 612, height: 792)
        do {
            try UIGraphicsPDFRenderer(bounds: carta).writePDF(to: url) { ctx in
                for img in vistas {
                    ctx.beginPage()
                    let e = min(carta.width / img.size.width, carta.height / img.size.height)
                    let w = img.size.width * e, h = img.size.height * e
                    img.draw(in: CGRect(x: (carta.width - w) / 2, y: (carta.height - h) / 2, width: w, height: h))
                }
            }
            envio = Envio(items: [url])
        } catch { print(error) }
    }
}

struct Envio: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct Compartir: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

struct Camara: UIViewControllerRepresentable {
    let fin: ([UIImage]) -> Void
    func makeCoordinator() -> Coord { Coord(fin) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let v = VNDocumentCameraViewController()
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}

    final class Coord: NSObject, VNDocumentCameraViewControllerDelegate {
        let fin: ([UIImage]) -> Void
        init(_ fin: @escaping ([UIImage]) -> Void) { self.fin = fin }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith s: VNDocumentCameraScan) {
            fin((0..<s.pageCount).map { s.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { fin([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { fin([]) }
    }
}
