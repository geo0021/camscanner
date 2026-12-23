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
    @State private var renombrando: Documento?
    @State private var nombre = ""
    @State private var busqueda = ""

    var visibles: [Documento] {
        busqueda.isEmpty ? almacen.docs : almacen.docs.filter { $0.nombre.localizedStandardContains(busqueda) }
    }

    func pedirNombre(_ d: Documento?) {
        nombre = d?.nombre ?? ""
        renombrando = d
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(visibles) { d in
                    NavigationLink(value: d) { Fila(doc: d) }
                        .swipeActions {
                            Button("Borrar", role: .destructive) { almacen.borrar(d) }
                            Button("Renombrar") { pedirNombre(d) }.tint(.blue)
                        }
                        .contextMenu { Button("Renombrar") { pedirNombre(d) } }
                }
            }
            .searchable(text: $busqueda, prompt: "Buscar documento")
            .alert("Nombre del documento", isPresented: Binding(get: { renombrando != nil }, set: { if !$0 { renombrando = nil } })) {
                TextField("Nombre", text: $nombre)
                Button("Guardar") { if let d = renombrando { almacen.renombrar(d, a: nombre) } }
                Button("Cancelar", role: .cancel) {}
            }
            .navigationTitle("ScanPro")
            .navigationDestination(for: Documento.self) { Detalle(doc: $0) }
            .toolbar {
                PhotosPicker(selection: $fotos, matching: .images) { Image(systemName: "photo.on.rectangle") }
                Button { escaneando = true } label: { Image(systemName: "doc.viewfinder") }
            }
            .fullScreenCover(isPresented: $escaneando) {
                Camara { imagenes in
                    escaneando = false
                    let nuevo = almacen.guardar(imagenes)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { pedirNombre(nuevo) }
                }.ignoresSafeArea()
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
                    pedirNombre(almacen.guardar(imagenes))
                    fotos = []
                }
            }
            .alert("No se pudo guardar", isPresented: .constant(almacen.error != nil)) {
                Button("OK") { almacen.error = nil }
            } message: { Text(almacen.error ?? "") }
        }
    }
}

struct Fila: View {
    let doc: Documento
    var body: some View {
        HStack(spacing: 12) {
            if let u = doc.paginas.first, let img = UIImage(contentsOfFile: u.path)?.preparingThumbnail(of: CGSize(width: 150, height: 200)) {
                Image(uiImage: img).resizable().scaledToFill().frame(width: 48, height: 64).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            VStack(alignment: .leading) {
                Text(doc.nombre).lineLimit(2)
                Text("\(doc.fecha.formatted(date: .abbreviated, time: .shortened)) · \(doc.paginas.count) pág.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
                Button("Exportar fotos (JPG)") { jpg() }
            } label: { Image(systemName: "square.and.arrow.up") }
        }
        .task(id: filtro) {
            vistas = doc.paginas.compactMap { UIImage(contentsOfFile: $0.path) }.map { aplicar(filtro, $0) }
        }
        .sheet(item: $envio) { Compartir(items: $0.items) }
    }

    func jpg() {
        let tmp = FileManager.default.temporaryDirectory
        let urls: [URL] = vistas.enumerated().compactMap { i, img in
            let url = tmp.appendingPathComponent("\(doc.nombre) \(i + 1).jpg")
            return (try? img.jpegData(compressionQuality: 0.85)?.write(to: url)) == nil ? nil : url
        }
        envio = Envio(items: urls)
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
