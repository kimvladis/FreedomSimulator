# 🌳 Какую конфигурацию использовать?

```
                    Нужно отладить баг?
                            │
                            ▼
           ┌────────────────┴────────────────┐
           │                                 │
       Баг только                     Баг воспроизводится
     на production API?               на любом окружении?
           │                                 │
           ▼                                 ▼
    ┌──────┴──────┐                   USE DEVELOPMENT
    │             │                         ✅
    ▼             ▼
Нужен полный  Достаточно     • Быстрый запуск
 дебаг?       crashlog?      • Breakpoints
    │             │           • Локальное API
    ▼             ▼           • Максимум информации
    
 ProductionDebug  Production
      │           + symbols
      │                │
      ▼                ▼
      
✅ Полный дебаг    ⚠️ Ограниченный дебаг
  • Breakpoints      • Breakpoints работают
  • po/lldb          • po может не работать
  • Видны все vars   • Vars оптимизированы
  • -Onone           • -O оптимизация
  • DEBUG флаг       • PRODUCTION флаг
                     • Быстрее работает


                    Тестирование перед релизом?
                            │
                            ▼
                    ┌───────┴───────┐
                    │               │
                ручное        автотесты?
               тестирование      │
                    │            ▼
                    │       USE STAGING
                    │           ✅
                    │       • CI/CD
                    │       • Стабильное API
                    │       • Тестовые данные
                    │       
                    ▼
            USE Production
                  ✅
            • Релизная сборка
            • Для App Store
            • Максимальная производительность
```

## 📊 Матрица выбора

| Сценарий | Конфигурация | Причина |
|----------|--------------|---------|
| 🐛 Локальная разработка | **Development** | Быстрая итерация |
| 🧪 Баг на production API | **ProductionDebug** | Полный дебаг + prod API |
| 📱 Ручное тестирование | **Staging** | Стабильная тестовая среда |
| 🚀 Сборка для App Store | **Production** | Максимальная оптимизация |
| 💥 Анализ крашей | **Production + symbols** | dSYM для symbolication |
| ⚡ Профилирование | **Production** | Реальная производительность |

## 🎯 Когда использовать ProductionDebug

### ✅ Используйте:
- Баг воспроизводится ТОЛЬКО на production API
- Нужно дебажить интеграцию с backend
- Тестируете edge cases с реальными данными
- Проверяете поведение с production настройками
- Нужен step-by-step дебаг сложной логики

### ❌ НЕ используйте:
- Для обычной разработки (используйте Development)
- Для сборки в App Store (используйте Production)
- Для CI/CD (используйте Staging)
- Если баг воспроизводится локально (используйте Development)

## 🔄 Workflow по окружениям

```
Development          Staging           ProductionDebug      Production
    │                   │                    │                  │
    │ ✅ Feature done   │                    │                  │
    ├──────────────────►│                    │                  │
    │                   │ ✅ QA passed       │                  │
    │                   ├───────────────────►│                  │
    │                   │                    │ ✅ Edge cases OK │
    │                   │                    ├─────────────────►│
    │                   │                    │                  │ ✅ Released
    │                   │                    │                  │
    │                   │  ❌ Bug found      │                  │
    │◄──────────────────┼────────────────────┼──────────────────┤
    │                   │                    │                  │
    └─ Fix bug          │                    │                  │
```

## 💡 Pro Tips

### Быстрое переключение между схемами (⌘+<):
```
⌘ + < (Control + <)
```

### Сравнение конфигураций в коде:
```swift
func logCurrentConfig() {
    #if DEBUG
    print("🐛 Debug mode enabled")
    #endif
    
    #if PRODUCTION
    print("🚀 Production API: \(AppConfig.shared.apiEndpoint)")
    #endif
    
    #if STAGING
    print("🧪 Staging environment")
    #endif
    
    print("Optimization: \(isOptimized() ? "-O" : "-Onone")")
}

func isOptimized() -> Bool {
    #if DEBUG
    return false
    #else
    return true
    #endif
}
```

### Условная компиляция для разных конфигураций:
```swift
// Только для ProductionDebug (PRODUCTION && DEBUG)
#if PRODUCTION && DEBUG
    // Extra logging для production debugging
    Logger.enableVerboseMode()
#endif

// Только для чистого Production (PRODUCTION && !DEBUG)
#if PRODUCTION && !DEBUG
    // Отключаем все debug features
    Analytics.enableCrashReporting()
#endif
```

## 🎨 Визуальные отличия

Настройте разные цвета/бейджи для каждой конфигурации:

```swift
func setupAppearance() {
    #if PRODUCTION && DEBUG
    // ProductionDebug - оранжевый badge
    navigationController?.navigationBar.tintColor = .systemOrange
    #elseif PRODUCTION
    // Production - стандартный вид
    navigationController?.navigationBar.tintColor = .systemBlue
    #elseif STAGING
    // Staging - желтый badge
    navigationController?.navigationBar.tintColor = .systemYellow
    #else
    // Development - зеленый badge
    navigationController?.navigationBar.tintColor = .systemGreen
    #endif
}
```
