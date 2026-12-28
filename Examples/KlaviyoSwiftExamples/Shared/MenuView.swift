import KlaviyoForms
import KlaviyoSwift
import SwiftUI

struct MenuView: View {
    @EnvironmentObject var appState: AppState
    @State private var menuItems: [MenuItem] = []
    @State private var showingMap = false
    @State private var showingCheckout = false
    @State private var showingInbox = false
    @State private var showingAuthSettings = false
    @State private var manualFormId = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    HStack {
                        TextField("Form ID", text: $manualFormId)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Open Form") {
                            KlaviyoSDK().openForm(manualFormId)
                            print("📨 [Forms] Requested form: \(manualFormId)")
                        }
                        .disabled(manualFormId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    ForEach(menuItems, id: \.id) { item in
                        MenuItemRow(item: item, onAddToCart: { item in
                            appState.addToCart(item)
                        })
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .accessibilityIdentifier("menu_items_list")
            .navigationTitle("Select Your Items")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right") {
                        logout()
                    }
                    .accessibilityIdentifier("menu_log_out_button")
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingCheckout = true }) {
                        Image(appState.cartItems.isEmpty ? "emptyCart" : "FullCart")
                    }
                    .badge(appState.cartItems.count)
                    .id("cart-\(appState.cartItems.count)")
                    .accessibilityLabel("Cart")
                    .accessibilityValue("\(appState.cartItems.count) items")
                    .accessibilityIdentifier("menu_cart_button")
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Map", systemImage: "map") {
                        showingMap = true
                    }
                    .accessibilityIdentifier("menu_map_button")

                    // Mobile Inbox has no registration. Linking `KlaviyoInbox` and calling capture in the
                    // Notification Service Extension is all it takes; this only opens a screen that reads
                    // the captured pushes back.
                    Button("Inbox", systemImage: "tray") {
                        showingInbox = true
                    }
                    .accessibilityIdentifier("inbox_home_entry_button")

                    Spacer()

                    Button {
                        showingAuthSettings = true
                    } label: {
                        HStack {
                            Image(systemName: appState.isAuthTokenProviderEnabled ? "lock.fill" : "lock.open")

                            VStack(alignment: .center) {
                                Text("Zipcode: \(appState.userZipcode)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Text("Email: \(appState.userEmail)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.horizontal)
                        .frame(minHeight: 44)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Zipcode: \(appState.userZipcode), Email: \(appState.userEmail)")
                    .accessibilityHint("Opens settings to edit the JWT and the forms preview token.")
                    .accessibilityIdentifier("menu_auth_settings_button")

                    Spacer()

                    Button("Add Email", systemImage: "envelope") {
                        addEmail()
                    }
                    .accessibilityIdentifier("menu_add_email_button")
                }
            }
        }
        .onAppear {
            loadMenuItems()
            KlaviyoSDK().registerForInAppForms()
        }
        .sheet(isPresented: $showingMap) {
            MapView()
        }
        .sheet(isPresented: $showingCheckout) {
            CheckoutView(cartItems: $appState.cartItems)
        }
        .sheet(isPresented: $showingInbox) {
            InboxView()
        }
        .disabled(showingAuthSettings)
        .accessibilityHidden(showingAuthSettings)
        .overlay {
            ZStack(alignment: .bottom) {
                if showingAuthSettings {
                    Color.black.opacity(0.3)
                        .ignoresSafeArea()
                        .onTapGesture { showingAuthSettings = false }
                        .accessibilityHidden(true)
                        .transition(.opacity)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                Text("Auth token and forms preview")
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)

                                Spacer()

                                Button {
                                    showingAuthSettings = false
                                } label: {
                                    Image(systemName: "xmark")
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Close auth token and forms preview settings")
                                .accessibilityIdentifier("auth_settings_close_button")
                            }

                            AuthTokenProviderSettings()

                            FormsPreviewSettings()
                        }
                    }
                    .frame(maxHeight: 320)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { showingAuthSettings = false }
                    .transition(.move(edge: .bottom))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.easeInOut, value: showingAuthSettings)
    }

    private func loadMenuItems() {
        menuItems = [
            MenuItem(name: "Fish & Chips", id: 1, description: "Lightly battered & fried fresh cod and freshly cooked fries", price: 10.99),
            MenuItem(name: "Nicoise Salad", id: 2, description: "Delicious salad of mixed greens, tuna nicoise and balasamic vinagrette", price: 12.99),
            MenuItem(name: "Red Pork", id: 3, description: "Our take on the popular Chinese dish", price: 11.99),
            MenuItem(name: "Beef Bolognese", id: 4, description: "Traditional Italian Bolognese", price: 10.99)
        ]
    }

    private func logout() {
        appState.logout()
    }

    private func addEmail() {
        // This would show an alert to add email
        // For now, just a placeholder
    }
}

struct MenuItemRow: View {
    let item: MenuItem
    let onAddToCart: (MenuItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with name and price
            HStack {
                Text(item.name)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundColor(.primary)

                Spacer()

                Text("$\(String(format: "%.2f", item.price))")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundColor(.red)
            }

            // Description
            Text(item.description)
                .font(.body)
                .foregroundColor(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            // Add to Cart Button
            HStack {
                Button(action: { onAddToCart(item) }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundColor(.white)
                        Text("Add to Cart")
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(
                        LinearGradient(
                            gradient: Gradient(colors: [.red, .red.opacity(0.8)]),
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(25)
                }
                .accessibilityLabel("Add \(item.name) to cart")
                .accessibilityIdentifier("menu_item_add_to_cart_button_\(item.id)")

                Spacer()
            }
        }
        .padding(16)
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Previews

@available(iOS 17.0, *)
#Preview {
    @Previewable @State var appState: AppState = {
        let appState = AppState()
        appState.userZipcode = "02111"
        appState.userEmail = "john@tester.com"
        appState.cartItems = [
            MenuItem(name: "", id: 1, description: ""),
            MenuItem(name: "", id: 2, description: "")
        ]

        return appState
    }()

    MenuView()
        .environmentObject(appState)
}

@available(iOS 17.0, *)
#Preview("Empty Cart") {
    @Previewable @State var appState: AppState = {
        let appState = AppState()
        appState.userZipcode = "02111"
        appState.userEmail = "john@tester.com"
        appState.cartItems = []

        return appState
    }()

    MenuView()
        .environmentObject(appState)
}
