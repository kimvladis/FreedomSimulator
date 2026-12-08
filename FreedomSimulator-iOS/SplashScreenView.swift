import UIKit

class SplashScreenView: UIView {
    private let containerView = UIView()
    private let logoLabel = UILabel()
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let statusLabel = UILabel()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupView() {
        // Use a dark background to match the webview
        backgroundColor = .black
        
        // Container
        containerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(containerView)
        
        // Logo
        logoLabel.text = "🚀"
        logoLabel.font = .systemFont(ofSize: 80)
        logoLabel.textAlignment = .center
        logoLabel.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(logoLabel)
        
        // Title
        let titleLabel = UILabel()
        titleLabel.text = "Freedom Simulator"
        titleLabel.font = .systemFont(ofSize: 28, weight: .bold)
        titleLabel.textAlignment = .center
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(titleLabel)
        
        // Activity Indicator
        activityIndicator.color = .white
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(activityIndicator)
        
        // Status Label
        statusLabel.text = "Loading..."
        statusLabel.font = .systemFont(ofSize: 16, weight: .regular)
        statusLabel.textAlignment = .center
        statusLabel.textColor = .lightGray
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(statusLabel)
        
        NSLayoutConstraint.activate([
            // Container
            containerView.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor),
            containerView.centerYAnchor.constraint(equalTo: safeAreaLayoutGuide.centerYAnchor),
            containerView.widthAnchor.constraint(equalToConstant: 300),
            
            // Logo
            logoLabel.topAnchor.constraint(equalTo: containerView.topAnchor),
            logoLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            
            // Title
            titleLabel.topAnchor.constraint(equalTo: logoLabel.bottomAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            
            // Activity Indicator
            activityIndicator.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 40),
            activityIndicator.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),
            
            // Status Label
            statusLabel.topAnchor.constraint(equalTo: activityIndicator.bottomAnchor, constant: 16),
            statusLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])
    }
    
    func startAnimating() {
        activityIndicator.startAnimating()
    }
    
    func stopAnimating() {
        activityIndicator.stopAnimating()
    }
    
    func updateStatus(_ text: String) {
        statusLabel.text = text
    }
    
    func hide(animated: Bool = true, completion: (() -> Void)? = nil) {
        if animated {
            UIView.animate(withDuration: 0.3, animations: {
                self.alpha = 0
            }, completion: { _ in
                self.removeFromSuperview()
                completion?()
            })
        } else {
            removeFromSuperview()
            completion?()
        }
    }
}
