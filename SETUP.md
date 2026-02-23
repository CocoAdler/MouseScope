# MouseScope - Xcode Project Setup

This document explains how to configure the Xcode project for the LaunchAgent architecture.

## Project Structure

```
MouseScope/
├── MouseScopeApp/           # Host App (SwiftUI)
│   ├── MouseScopeApp.swift
│   ├── Info.plist
│   ├── MouseScopeApp.entitlements
│   └── LaunchAgents/
│       └── com.mousescope.agent.plist
├── MouseScopeAgent/         # LaunchAgent (background daemon)
│   ├── main.swift
│   ├── Info.plist
│   └── MouseScopeAgent.entitlements
└── MouseScope/              # (old CLI tool - can be removed)
    └── main.swift
```

## Step 1: Create the App Target

1. In Xcode, select **File → New → Target**
2. Choose **macOS → App**
3. Configure:
   - Product Name: `MouseScopeApp`
   - Bundle Identifier: `com.mousescope.app`
   - Interface: SwiftUI
   - Language: Swift
4. Click **Finish**
5. Delete the auto-generated files (ContentView.swift, MouseScopeAppApp.swift, Assets)
6. Drag `MouseScopeApp/MouseScopeApp.swift` into the target
7. Set the Info.plist: Target → Build Settings → search "Info.plist" → set to `MouseScopeApp/Info.plist`
8. Set Entitlements: Target → Build Settings → search "Entitlements" → set to `MouseScopeApp/MouseScopeApp.entitlements`

## Step 2: Create the Agent Target

1. In Xcode, select **File → New → Target**
2. Choose **macOS → Command Line Tool**
3. Configure:
   - Product Name: `MouseScopeAgent`
   - Bundle Identifier: `com.mousescope.agent`
   - Language: Swift
4. Click **Finish**
5. Delete the auto-generated main.swift
6. Drag `MouseScopeAgent/main.swift` into the target
7. Set the Info.plist: Target → Build Settings → search "Info.plist" → set to `MouseScopeAgent/Info.plist`
8. Set Entitlements: Target → Build Settings → search "Entitlements" → set to `MouseScopeAgent/MouseScopeAgent.entitlements`

## Step 3: Embed Agent in App Bundle

1. Select the **MouseScopeApp** target
2. Go to **Build Phases**
3. Click **+** → **New Copy Files Phase**
4. Configure:
   - Destination: `Executables`
   - Uncheck "Copy only when installing"
5. Click **+** under the phase and add `MouseScopeAgent`

## Step 4: Copy LaunchAgent plist

1. Select the **MouseScopeApp** target
2. Go to **Build Phases**
3. Click **+** → **New Copy Files Phase**
4. Rename to "Copy LaunchAgent Plist"
5. Configure:
   - Destination: `Wrapper`
   - Subpath: `Contents/Library/LaunchAgents`
6. Click **+** and add `com.mousescope.agent.plist`

## Step 5: Configure Build Settings

### For MouseScopeApp:
- **Deployment Target**: macOS 13.0 (minimum for SMAppService)
- **Code Sign Style**: Automatic
- **Development Team**: Your team ID
- **Hardened Runtime**: YES
- **App Sandbox**: NO (required for CGEventTap)

### For MouseScopeAgent:
- **Deployment Target**: macOS 13.0
- **Code Sign Style**: Automatic  
- **Development Team**: Same as App (CRITICAL!)
- **Hardened Runtime**: YES
- **App Sandbox**: NO (required for CGEventTap)
- **Skip Install**: YES

## Step 6: Set Target Dependencies

1. Select the **MouseScopeApp** target
2. Go to **Build Phases** → **Dependencies**
3. Click **+** and add `MouseScopeAgent`

## Step 7: Build and Run

1. Select the **MouseScopeApp** scheme
2. Build (⌘B)
3. Run (⌘R)
4. Click "Enable" to register the agent
5. Grant Accessibility permission when prompted

## Verification

After clicking "Enable":
1. The agent should start immediately (RunAtLoad)
2. Check Console.app for logs (filter by "mousescope")
3. Test button mappings

To verify the agent is registered:
```bash
launchctl list | grep mousescope
```

## Troubleshooting

### "Agent Not Found"
- Ensure the plist is at `MouseScopeApp.app/Contents/Library/LaunchAgents/com.mousescope.agent.plist`
- Check that BundleProgram path is correct

### "Requires Approval"
- The agent needs to be approved in System Settings → Login Items

### Event tap fails
- Grant Accessibility permission to MouseScopeAgent in System Settings → Privacy & Security → Accessibility

### Team ID mismatch
- Both targets MUST use the same Development Team for SMAppService to work
