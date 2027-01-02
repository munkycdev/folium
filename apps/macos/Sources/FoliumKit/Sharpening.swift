import FoliumBindings
import Foundation

/// Some cameras put only a small picture into their RAW files, and macOS cannot open every RAW file itself. Folium then
/// develops the file without any changes. That takes seconds, so it is done for a photo that somebody looks at (ADR 031).
extension EditModel {
    /// Whether the large view of a photo has only such a small picture, and Folium can make a larger one now.
    public func isSoft(_ photo: Int64) async -> Bool { await soft(photo) != nil }

    /// Keeps a sharp picture of the photo for the large view. Returns false if there is none that is larger.
    public func sharpen(_ photo: Int64) async -> Bool {
        // One of these can be the picture that the photo waits for.
        await versionsAreFinished()
        guard let (soft, file) = await soft(photo),
              let made = await develop(file, of: photo, longSide: Self.largest) else { return false }
        complete.insert(file.asset)
        guard max(made.width, made.height) > Int(soft.side) else { return false }
        let (folium, encode, room) = (folium, encode, room)
        return await Task.detached {
            guard let jpeg = encode(made) else { return false }
            return (try? folium.storePreview(asset: file.asset, jpeg: jpeg, free: room())) != nil
        }.value
    }

    /// Whether Folium can develop every pixel of this RAW file now. The name keeps it from another file of the photo.
    public func canDevelop(_ photo: Int64, named name: String) async -> Bool { await file(of: photo) { $0.name == name } != nil }

    /// All pixels of that file, without any changes. Nil also if a chosen version has taken its place meanwhile.
    public func everyPixel(_ photo: Int64, named name: String) async -> Developed? {
        await versionsAreFinished()
        guard await showsOriginal(photo), let file = await file(of: photo, where: { $0.name == name }) else { return nil }
        return await develop(file, of: photo, longSide: nil)
    }

    /// Whether the Catalog shows the photo as it is, because no version was chosen or that one is not finished.
    public func showsOriginal(_ photo: Int64) async -> Bool {
        guard let choice = await choice(for: photo) else { return true }
        return choice.remark != nil
    }

    private func soft(_ photo: Int64) async -> (SoftPicture, EditablePhoto)? {
        let folium = folium
        guard let soft = await Task.detached(operation: { try? folium.softPicture(capture: photo) }).value.flatMap({ $0 }),
              !complete.contains(soft.asset),
              let file = await file(of: photo, where: { $0.asset == soft.asset }) else { return nil }
        return (soft, file)
    }

    /// A RAW file that can be read now, and that was not tried in vain since Folium has started.
    private func file(of photo: Int64, where isMeant: @Sendable (EditablePhoto) -> Bool) async -> EditablePhoto? {
        guard helper != nil else { return nil }
        let folium = folium
        let files = await Task.detached { try? folium.filesToEdit(capture: photo) }.value ?? []
        return files.first { $0.isRaw && $0.at == .here && !hopeless.contains($0.asset) && isMeant($0) }
    }

    private func develop(_ file: EditablePhoto, of photo: Int64, longSide: Int?) async -> Developed? {
        // Somebody waits for this, and for the smaller copies nobody does.
        filling?.cancel()
        return await alone { [self] in await attempt(file, of: photo, longSide: longSide, in: $0) }
    }

    /// One after the other, because two helpers would share the memory. It ends early when its task is cancelled.
    func alone<Made: Sendable>(_ work: @escaping @MainActor (Darkroom) async -> Made?) async -> Made? {
        let before = sharpening
        let made = Task { () -> Made? in
            await before?.value
            await versionsAreFinished()
            guard !Task.isCancelled, let helper else { return nil }
            lent += 1
            defer {
                lent -= 1
                finishVersions()
            }
            let darkroom = Darkroom(helper)
            let made = await withTaskCancellationHandler { await work(darkroom) } onCancel: {
                Task { await darkroom.close() }
            }
            await darkroom.close()
            return made
        }
        let mine = Task { _ = await made.value }
        sharpening = mine
        // A task that has ended keeps what it made, which can be all pixels of a photo.
        defer { if sharpening == mine { sharpening = nil } }
        return await withTaskCancellationHandler { await made.value } onCancel: { made.cancel() }
    }

    /// Versions that somebody chose go first. Nothing is taken from them.
    private func versionsAreFinished() async {
        while isFinishing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func attempt(_ file: EditablePhoto, of photo: Int64, longSide: Int?, in darkroom: Darkroom) async -> Developed? {
        let folium = folium
        let content = await Task.detached { try? folium.readToEdit(capture: photo, asset: file.asset) }.value
        guard case .read(let bytes) = content, !Task.isCancelled else { return nil }
        do {
            try await darkroom.open(bytes, isRaw: true)
            try Task.checkCancellation()
            return try await darkroom.finish(Adjustments(), longSide: longSide)
        } catch {
            // Its camera is not known, or it stops the helper. The picture of the camera stays, and nobody waits again.
            if !Task.isCancelled { hopeless.insert(file.asset) }
            return nil
        }
    }
}
