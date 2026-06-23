# 🚨 Быстрая инструкция: Отладка Production

## Шаги для настройки ProductionDebug

### 1. Добавить Build Configuration (один раз)
```
Xcode
  → Кликните на проект "FreedomSimulator" (синяя иконка)
  → Вкладка "Info"
  → Раздел "Configurations"
  → Нажмите "+" под списком
  → Duplicate "Release"
  → Переименуйте в "ProductionDebug"
  → В столбце справа выберите "Config/ProductionDebug.xcconfig"
```

### 2. Создать Scheme (один раз)
```
Product
  → Scheme
  → Manage Schemes...
  → Нажмите "+"
  → Name: FreedomSimulator (ProductionDebug)
  → Target: FreedomSimulator-iOS
  → ✅ Shared (если хотите в Git)
  → Close

Product
  → Scheme
  → Edit Scheme...
  → Run (слева)
  → Info (справа)
  → Build Configuration: ProductionDebug
  → Close
```

### 3. Запустить отладку
```
Product
  → Scheme
  → FreedomSimulator (ProductionDebug)
  → ⌘R (Run)
```

## Что получаете:

✅ **Production API endpoint** - тестируете реальный backend  
✅ **Breakpoints работают** - можете ставить точки останова  
✅ **LLDB доступен** - можете использовать `po`, `frame variable`  
✅ **Нет оптимизаций** - все переменные видны  
✅ **Отдельный Bundle ID** - можно установить рядом с production  
✅ **Отдельная иконка** - "Freedom (Prod Debug)" в названии  

## Альтернатива (если не хотите создавать конфигурацию):

### Быстрый способ через Staging:

1. Откройте `Config/Staging.xcconfig`
2. Временно замените endpoint:
   ```
   FREEDOM_API_ENDPOINT = https://ai-chat.chocodev.kz/api/auth/generate-token
   ```
3. Product → Scheme → FreedomSimulator (Staging) → ⌘R
4. **НЕ ЗАБУДЬТЕ ВЕРНУТЬ ОБРАТНО!**

## Команды для терминала:

### Clean build:
```bash
xcodebuild clean -scheme "FreedomSimulator (ProductionDebug)"
```

### Build:
```bash
xcodebuild build -scheme "FreedomSimulator (ProductionDebug)" -configuration ProductionDebug
```

### Run на симуляторе:
```bash
xcodebuild test -scheme "FreedomSimulator (ProductionDebug)" -destination 'platform=iOS Simulator,name=iPhone 15 Pro'
```

## Отличия конфигураций:

| Параметр | Development | Staging | Production | **ProductionDebug** |
|----------|-------------|---------|------------|---------------------|
| API | localhost | staging | **prod** | **prod** ✅ |
| Оптимизация | -Onone | -Onone | -O | **-Onone** ✅ |
| Debug символы | ✅ | ✅ | ⚠️ | **✅** |
| Breakpoints | ✅ | ✅ | ⚠️ | **✅** |
| Bundle ID | .dev | .staging | .ios | **.ios.debug** ✅ |

## Проверка текущей конфигурации:

В коде добавьте:
```swift
#if DEBUG
print("🐛 DEBUG MODE")
#endif

#if PRODUCTION
print("🚀 PRODUCTION API")
#endif

print("📍 API: \(AppConfig.shared.apiEndpoint)")
print("📦 Bundle: \(Bundle.main.bundleIdentifier ?? "unknown")")
```

Для **ProductionDebug** должно вывести:
```
🐛 DEBUG MODE
🚀 PRODUCTION API
📍 API: https://ai-chat.chocodev.kz/api/auth/generate-token
📦 Bundle: com.freedom-simulator.ios.debug
```
