import SwiftUI

struct GardenPlantCard: View {
    let plant: Plant
    let recommendation: CareRecommendation

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PlantPhotoView(photoData: plant.photo, cornerRadius: 0, maxPixels: 600)
                .aspectRatio(1, contentMode: .fit)
            VStack(alignment: .leading, spacing: 4) {
                Text(plant.displayName)
                    .font(.headline)
                    .lineLimit(2)
                Text(recommendation.displayStatus)
                    .font(.subheadline.weight(recommendation.status.isDue ? .semibold : .regular))
                    .foregroundStyle(recommendation.status.isDue ? BotanicalTheme.attention : .secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .background(BotanicalTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: BotanicalTheme.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
