# Configuration Files Setup

## 📝 Настройка .xcconfig файлов в Xcode

### Шаг 1: Добавьте .xcconfig файлы в проект

1. Откройте Xcode
2. В Project Navigator найдите папку `Config`
3. Если папка не видна:
   - Правой кнопкой на `FreedomSimulator` → `Add Files to "FreedomSimulator"...`
   - Выберите папку `Config`
   - ☑ Create folder references
   - Add

### Шаг 2: Назначьте конфигурации к Build Configurations

1. Выберите проект `FreedomSimulator` в Project Navigator (синяя иконка)
2. В центральной панели выберите проект (не Target!)
3. Вкладка `Info`
4. Раскройте раздел `Configurations`
5. Для каждой конфигурации выберите соответствующий файл:

```
Configuration      Based on Configuration File
──────────────────────────────────────────────────────
Debug              Development.xcconfig
Release            Production.xcconfig
```

**Если нужен Staging:**
1. Нажмите `+` под Configurations
2. Duplicate "Release"
3. Назовите "Staging"
4. Выберите `Staging.xcconfig`

### Шаг 3: Создайте Schemes для каждого окружения

#### Development Scheme (по умолчанию)
```
Product → Scheme → Edit Scheme...
Run → Info
Build Configuration: Debug
```

#### Staging Scheme
```
Product → Scheme → Manage Schemes...
+ (Plus button)
Name: FreedomSimulator (Staging)
Target: FreedomSimulator-iOS

Edit → Run → Info
Build Configuration: Staging
```

#### Production Scheme
```
Product → Scheme → Manage Schemes...
+ (Plus button)  
Name: FreedomSimulator (Production)
Target: FreedomSimulator-iOS

Edit → Run → Info
Build Configuration: Release

Edit → Archive
Build Configuration: Release
```

## 🔧 Редактирование конфигураций

### Development.xcconfig
```bash
FREEDOM_API_ENDPOINT = http://localhost:3000
FREEDOM_API_KEY = dev_api_key_here
FREEDOM_USE_NATIVE_FETCH = false
PRODUCT_BUNDLE_IDENTIFIER = kz.chocodev.freedomsimulator.dev
```

### Staging.xcconfig
```bash
FREEDOM_API_ENDPOINT = https://staging-api.chocodev.kz
FREEDOM_API_KEY = staging_api_key_here
FREEDOM_USE_NATIVE_FETCH = true
PRODUCT_BUNDLE_IDENTIFIER = kz.chocodev.freedomsimulator.staging
```

### Production.xcconfig
```bash
FREEDOM_API_ENDPOINT = https://api.chocodev.kz
FREEDOM_API_KEY = prod_api_key_here
FREEDOM_USE_NATIVE_FETCH = true
PRODUCT_BUNDLE_IDENTIFIER = kz.chocodev.freedomsimulator
```

## ✅ Проверка

### В коде:
```swift
let config = AppConfig.shared
print("API Endpoint: \(config.apiEndpoint)")
print("API Key: \(config.apiKey)")
print("Use Native: \(config.useNativeFetch)")
print("Is Production: \(config.isProduction)")
```

### При запуске:
В консоли Xcode должно появиться:
```
🔧 App Configuration:
   Environment: Development/Staging/Production
   Display Name: Freedom (Dev)/Freedom (Staging)/Freedom Simulator
   Bundle ID: kz.chocodev.freedomsimulator.dev/.staging/
   API Endpoint: http://localhost:3000 или https://...
   Use Native Fetch: false/true
   API Key: dev_api_ke***
```

## 🚀 Сборка для разных окружений

### Development
```bash
# В Xcode:
Product → Scheme → FreedomSimulator
Product → Run (⌘R)
```

### Staging
```bash
# В Xcode:
Product → Scheme → FreedomSimulator (Staging)
Product → Run (⌘R)

# Или через командную строку:
xcodebuild -scheme "FreedomSimulator (Staging)" -configuration Staging
```

### Production
```bash
# В Xcode:
Product → Scheme → FreedomSimulator (Production)
Product → Archive (⌘B → Product → Archive)

# Или через командную строку:
xcodebuild -scheme "FreedomSimulator (Production)" -configuration Release archive
```

## 📱 TestFlight / App Store

**Важно:** Для Production используйте Release configuration с Production.xcconfig

1. Product → Scheme → FreedomSimulator (Production)
2. Product → Archive
3. Distribute App → App Store Connect
4. Upload

Переменные из `Production.xcconfig` будут "зашиты" в приложение! ✅

## 🔒 Безопасность

❌ **НЕ коммитьте** секретные ключи в Git!

Создайте `.xcconfig.template` файлы:
```bash
# Production.xcconfig.template
FREEDOM_API_ENDPOINT = https://api.chocodev.kz
FREEDOM_API_KEY = YOUR_KEY_HERE
```

В `.gitignore`:
```
Config/*.xcconfig
!Config/*.xcconfig.template
```

## 🐛 Отладка

Если переменные не работают:

1. **Clean Build Folder:** Product → Clean Build Folder (⇧⌘K)
2. **Rebuild:** Product → Build (⌘B)
3. **Проверьте Info.plist:** значения должны быть `$(VARIABLE_NAME)`
4. **Проверьте Configuration:** Project → Info → Configurations
5. **Проверьте Scheme:** Product → Scheme → Edit Scheme → Run → Info → Build Configuration

## 🔍 Отладка Production сборки

У вас есть несколько вариантов для отладки production:

### Вариант 1: ProductionDebug конфигурация (рекомендуется)

Создан файл `ProductionDebug.xcconfig` с production API, но с debug capabilities:

1. **Добавьте Build Configuration:**
   ```
   Xcode → Project → Info → Configurations
   + (под Configurations)
   Duplicate "Release" → Назовите "ProductionDebug"
   Выберите: ProductionDebug.xcconfig
   ```

2. **Создайте Scheme:**
   ```
   Product → Scheme → Manage Schemes...
   + (Plus button)
   Name: FreedomSimulator (ProductionDebug)
   Target: FreedomSimulator-iOS
   
   Edit → Run → Info
   Build Configuration: ProductionDebug
   ```

3. **Запустите:**
   ```
   Product → Scheme → FreedomSimulator (ProductionDebug)
   Product → Run (⌘R)
   ```

**Преимущества:**
- ✅ Полная отладка (breakpoints, lldb, po)
- ✅ Production API endpoint
- ✅ Отдельный Bundle ID (можно установить вместе с prod версией)
- ✅ Без оптимизаций кода (легче дебажить)

### Вариант 2: Production с debug символами

В `Production.xcconfig` добавлены:
```
DEBUG_INFORMATION_FORMAT = dwarf-with-dsym
GCC_GENERATE_DEBUGGING_SYMBOLS = YES
```

**Преимущества:**
- ✅ Breakpoints работают
- ✅ Crash logs читаемые
- ⚠️ Код оптимизирован (-O), некоторые переменные могут быть недоступны

### Вариант 3: Staging с production endpoint

Временно измените `Staging.xcconfig`:
```bash
FREEDOM_API_ENDPOINT = https://ai-chat.chocodev.kz/api/auth/generate-token
```

Запустите через Staging scheme.

### Дополнительные настройки для отладки

В `ProductionDebug.xcconfig` можно добавить:
```
// Больше информации в логах
ENABLE_NS_ASSERTIONS = YES
GCC_OPTIMIZATION_LEVEL = 0

// Sanitizers для поиска багов
ENABLE_ADDRESS_SANITIZER = YES
ENABLE_THREAD_SANITIZER = YES

// Больше проверок во время выполнения
ENABLE_TESTABILITY = YES
```
