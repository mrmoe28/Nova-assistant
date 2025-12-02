import Foundation
import CoreLocation
import WeatherKit

struct WeatherData {
    let temperature: Double
    let feelsLike: Double
    let condition: String
    let conditionSymbol: String
    let humidity: Double
    let windSpeed: Double
    let uvIndex: Int
    let highTemp: Double
    let lowTemp: Double
    let location: String
    
    var summary: String {
        let tempF = Int(temperature)
        let feelsF = Int(feelsLike)
        let highF = Int(highTemp)
        let lowF = Int(lowTemp)
        
        return """
        Weather in \(location):
        • Current: \(tempF)°F (\(condition))
        • Feels like: \(feelsF)°F
        • High/Low: \(highF)°F / \(lowF)°F
        • Humidity: \(Int(humidity * 100))%
        • Wind: \(Int(windSpeed)) mph
        • UV Index: \(uvIndex)
        """
    }
}

@Observable
final class WeatherService {
    static let shared = WeatherService()
    
    var currentWeather: WeatherData?
    var isLoading: Bool = false
    var errorMessage: String?
    
    private let weatherService = WeatherKit.WeatherService.shared
    
    private init() {}
    
    @MainActor
    func fetchWeather(for location: CLLocation, locationName: String) async {
        isLoading = true
        errorMessage = nil
        
        do {
            let weather = try await weatherService.weather(for: location)
            
            let current = weather.currentWeather
            let daily = weather.dailyForecast.first
            
            currentWeather = WeatherData(
                temperature: current.temperature.converted(to: .fahrenheit).value,
                feelsLike: current.apparentTemperature.converted(to: .fahrenheit).value,
                condition: current.condition.description,
                conditionSymbol: current.symbolName,
                humidity: current.humidity,
                windSpeed: current.wind.speed.converted(to: .milesPerHour).value,
                uvIndex: current.uvIndex.value,
                highTemp: daily?.highTemperature.converted(to: .fahrenheit).value ?? 0,
                lowTemp: daily?.lowTemperature.converted(to: .fahrenheit).value ?? 0,
                location: locationName
            )
            
            isLoading = false
        } catch {
            print("Weather error: \(error)")
            errorMessage = error.localizedDescription
            isLoading = false
            
            // Fallback to free API if WeatherKit fails
            await fetchWeatherFallback(for: location, locationName: locationName)
        }
    }
    
    /// Fallback using Open-Meteo (free, no API key)
    @MainActor
    private func fetchWeatherFallback(for location: CLLocation, locationName: String) async {
        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        
        let urlString = "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m&daily=temperature_2m_max,temperature_2m_min,uv_index_max&temperature_unit=fahrenheit&wind_speed_unit=mph&timezone=auto"
        
        guard let url = URL(string: urlString) else { return }
        
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let current = json["current"] as? [String: Any],
               let daily = json["daily"] as? [String: Any] {
                
                let temp = current["temperature_2m"] as? Double ?? 0
                let feelsLike = current["apparent_temperature"] as? Double ?? 0
                let humidity = (current["relative_humidity_2m"] as? Double ?? 0) / 100
                let windSpeed = current["wind_speed_10m"] as? Double ?? 0
                let weatherCode = current["weather_code"] as? Int ?? 0
                
                let highs = daily["temperature_2m_max"] as? [Double] ?? []
                let lows = daily["temperature_2m_min"] as? [Double] ?? []
                let uvIndices = daily["uv_index_max"] as? [Double] ?? []
                
                currentWeather = WeatherData(
                    temperature: temp,
                    feelsLike: feelsLike,
                    condition: weatherCodeToCondition(weatherCode),
                    conditionSymbol: weatherCodeToSymbol(weatherCode),
                    humidity: humidity,
                    windSpeed: windSpeed,
                    uvIndex: Int(uvIndices.first ?? 0),
                    highTemp: highs.first ?? 0,
                    lowTemp: lows.first ?? 0,
                    location: locationName
                )
                
                errorMessage = nil
            }
        } catch {
            print("Fallback weather error: \(error)")
        }
    }
    
    private func weatherCodeToCondition(_ code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1, 2, 3: return "Partly Cloudy"
        case 45, 48: return "Foggy"
        case 51, 53, 55: return "Drizzle"
        case 61, 63, 65: return "Rain"
        case 71, 73, 75: return "Snow"
        case 77: return "Snow Grains"
        case 80, 81, 82: return "Rain Showers"
        case 85, 86: return "Snow Showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with Hail"
        default: return "Unknown"
        }
    }
    
    private func weatherCodeToSymbol(_ code: Int) -> String {
        switch code {
        case 0: return "sun.max.fill"
        case 1, 2, 3: return "cloud.sun.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 61, 63, 65, 80, 81, 82: return "cloud.rain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

