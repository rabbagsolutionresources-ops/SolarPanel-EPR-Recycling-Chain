;; SolarPanel EPR Recycling Chain - Ownership and Location History Contract
;; This contract tracks installation sites, ownership transfers, and decommission events
;; throughout the solar panel lifecycle for comprehensive EPR compliance.

;; ========================================
;; CONSTANTS
;; ========================================

;; Error codes
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_PANEL_NOT_FOUND (err u201))
(define-constant ERR_INSTALLATION_EXISTS (err u202))
(define-constant ERR_INSTALLATION_NOT_FOUND (err u203))
(define-constant ERR_INVALID_STATUS (err u204))
(define-constant ERR_INVALID_COORDINATES (err u205))
(define-constant ERR_ALREADY_DECOMMISSIONED (err u206))
(define-constant ERR_NOT_CURRENT_OWNER (err u207))
(define-constant ERR_INVALID_CAPACITY (err u208))

;; Installation status codes
(define-constant STATUS_INSTALLED u1)
(define-constant STATUS_OPERATIONAL u2)
(define-constant STATUS_MAINTENANCE u3)
(define-constant STATUS_DECOMMISSIONED u4)
(define-constant STATUS_REMOVED u5)

;; Installation types
(define-constant INSTALL_RESIDENTIAL u1)
(define-constant INSTALL_COMMERCIAL u2)
(define-constant INSTALL_UTILITY u3)
(define-constant INSTALL_COMMUNITY u4)

;; Maximum values for validation
(define-constant MAX_LATITUDE u9000)  ;; 90.00 degrees * 100 for precision
(define-constant MIN_LATITUDE u0)     ;; -90.00 degrees mapped to 0-18000 range
(define-constant MAX_LONGITUDE u36000) ;; 180.00 degrees * 100 for precision
(define-constant MIN_LONGITUDE u0)    ;; -180.00 degrees mapped to 0-36000 range
(define-constant MAX_PANELS_PER_INSTALLATION u10000)

;; ========================================
;; DATA MAPS AND VARIABLES
;; ========================================

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Global counters
(define-data-var next-installation-id uint u1)
(define-data-var next-transfer-id uint u1)
(define-data-var total-installations uint u0)

;; Panel ownership: panel-id -> current owner info
(define-map panel-ownership
    uint
    {
        current-owner: principal,
        installation-id: (optional uint),
        status: uint,
        last-updated: uint
    }
)

;; Installation registry: installation-id -> installation details
(define-map installations
    uint
    {
        owner: principal,
        installer: principal,
        site-name: (string-ascii 100),
        installation-type: uint,
        latitude: uint,  ;; Multiplied by 100 for precision
        longitude: uint, ;; Multiplied by 100 for precision
        address: (string-ascii 200),
        installation-date: uint,
        commissioned-date: (optional uint),
        decommission-date: (optional uint),
        total-capacity-watts: uint,
        panel-count: uint,
        status: uint,
        notes: (string-ascii 500)
    }
)

;; Installation panels: installation-id -> list of panel IDs
(define-map installation-panels uint (list 10000 uint))

;; Panel transfer history: transfer-id -> transfer details
(define-map transfer-history
    uint
    {
        panel-id: uint,
        from-owner: principal,
        to-owner: principal,
        from-installation: (optional uint),
        to-installation: (optional uint),
        transfer-date: uint,
        transfer-type: (string-ascii 50),
        documentation-hash: (buff 32),
        verified: bool
    }
)

;; Panel transfer tracking: panel-id -> list of transfer IDs
(define-map panel-transfers uint (list 1000 uint))

;; Owner installations: owner -> list of installation IDs
(define-map owner-installations principal (list 1000 uint))

;; Location-based installation tracking: location-hash -> installation-id
(define-map location-installations (buff 20) uint)

;; ========================================
;; PRIVATE FUNCTIONS
;; ========================================

;; Check if caller is contract owner
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

;; Validate installation status
(define-private (is-valid-status (status uint))
    (or (is-eq status STATUS_INSTALLED)
        (or (is-eq status STATUS_OPERATIONAL)
            (or (is-eq status STATUS_MAINTENANCE)
                (or (is-eq status STATUS_DECOMMISSIONED)
                    (is-eq status STATUS_REMOVED)
                )
            )
        )
    )
)

;; Validate installation type
(define-private (is-valid-installation-type (install-type uint))
    (or (is-eq install-type INSTALL_RESIDENTIAL)
        (or (is-eq install-type INSTALL_COMMERCIAL)
            (or (is-eq install-type INSTALL_UTILITY)
                (is-eq install-type INSTALL_COMMUNITY)
            )
        )
    )
)

;; Validate coordinates (simplified validation)
(define-private (is-valid-coordinates (lat uint) (lon uint))
    (and (>= lat MIN_LATITUDE)
         (<= lat MAX_LATITUDE)
         (>= lon MIN_LONGITUDE)
         (<= lon MAX_LONGITUDE)
    )
)

;; Check if panel is owned by caller
(define-private (is-panel-owner (panel-id uint))
    (match (map-get? panel-ownership panel-id)
        ownership (is-eq tx-sender (get current-owner ownership))
        false
    )
)

;; Add panel to installation
(define-private (add-panel-to-installation (installation-id uint) (panel-id uint))
    (let
        (
            (current-panels (default-to (list) (map-get? installation-panels installation-id)))
        )
        (map-set installation-panels installation-id 
            (unwrap-panic (as-max-len? (append current-panels panel-id) u10000))
        )
    )
)

;; Add installation to owner's list
(define-private (add-installation-to-owner (owner principal) (installation-id uint))
    (let
        (
            (current-installations (default-to (list) (map-get? owner-installations owner)))
        )
        (map-set owner-installations owner 
            (unwrap-panic (as-max-len? (append current-installations installation-id) u1000))
        )
    )
)

;; Add transfer to panel history
(define-private (add-transfer-to-panel (panel-id uint) (transfer-id uint))
    (let
        (
            (current-transfers (default-to (list) (map-get? panel-transfers panel-id)))
        )
        (map-set panel-transfers panel-id 
            (unwrap-panic (as-max-len? (append current-transfers transfer-id) u1000))
        )
    )
)

;; Generate location hash for tracking
(define-private (generate-location-hash (lat uint) (lon uint))
    (hash160 (concat (unwrap-panic (to-consensus-buff? lat)) (unwrap-panic (to-consensus-buff? lon))))
)

;; ========================================
;; PUBLIC FUNCTIONS
;; ========================================

;; Initialize panel ownership (typically called by manufacturer contract)
(define-public (initialize-panel-ownership 
    (panel-id uint)
    (initial-owner principal)
    )
    (begin
        ;; Only contract owner can initialize panel ownership
        (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
        
        ;; Set initial ownership
        (map-set panel-ownership panel-id {
            current-owner: initial-owner,
            installation-id: none,
            status: STATUS_INSTALLED,
            last-updated: stacks-block-height
        })
        
        (ok true)
    )
)

;; Create new installation record
(define-public (create-installation
    (site-name (string-ascii 100))
    (installation-type uint)
    (latitude uint)
    (longitude uint)
    (address (string-ascii 200))
    (total-capacity-watts uint)
    (notes (string-ascii 500))
    )
    (let
        (
            (installation-id (var-get next-installation-id))
            (location-hash (generate-location-hash latitude longitude))
        )
        ;; Validate inputs
        (asserts! (is-valid-installation-type installation-type) ERR_INVALID_STATUS)
        (asserts! (is-valid-coordinates latitude longitude) ERR_INVALID_COORDINATES)
        (asserts! (> total-capacity-watts u0) ERR_INVALID_CAPACITY)
        
        ;; Create installation record
        (map-set installations installation-id {
            owner: tx-sender,
            installer: tx-sender,
            site-name: site-name,
            installation-type: installation-type,
            latitude: latitude,
            longitude: longitude,
            address: address,
            installation-date: stacks-block-height,
            commissioned-date: none,
            decommission-date: none,
            total-capacity-watts: total-capacity-watts,
            panel-count: u0,
            status: STATUS_INSTALLED,
            notes: notes
        })
        
        ;; Initialize empty panel list
        (map-set installation-panels installation-id (list))
        
        ;; Map location to installation
        (map-set location-installations location-hash installation-id)
        
        ;; Add to owner's installations
        (add-installation-to-owner tx-sender installation-id)
        
        ;; Update counters
        (var-set next-installation-id (+ installation-id u1))
        (var-set total-installations (+ (var-get total-installations) u1))
        
        (ok installation-id)
    )
)

;; Install panel at location
(define-public (install-panel
    (panel-id uint)
    (installation-id uint)
    )
    (let
        (
            (ownership (unwrap! (map-get? panel-ownership panel-id) ERR_PANEL_NOT_FOUND))
            (installation (unwrap! (map-get? installations installation-id) ERR_INSTALLATION_NOT_FOUND))
        )
        ;; Check authorization
        (asserts! (is-panel-owner panel-id) ERR_NOT_CURRENT_OWNER)
        (asserts! (is-eq tx-sender (get owner installation)) ERR_NOT_AUTHORIZED)
        
        ;; Verify installation is not decommissioned
        (asserts! (not (is-eq (get status installation) STATUS_DECOMMISSIONED)) ERR_ALREADY_DECOMMISSIONED)
        
        ;; Update panel ownership with installation
        (map-set panel-ownership panel-id
            (merge ownership {
                installation-id: (some installation-id),
                status: STATUS_OPERATIONAL,
                last-updated: stacks-block-height
            })
        )
        
        ;; Add panel to installation
        (add-panel-to-installation installation-id panel-id)
        
        ;; Update installation panel count
        (map-set installations installation-id
            (merge installation {
                panel-count: (+ (get panel-count installation) u1),
                commissioned-date: (if (is-none (get commissioned-date installation)) 
                                      (some stacks-block-height) 
                                      (get commissioned-date installation))
            })
        )
        
        (ok true)
    )
)

;; Transfer panel ownership
(define-public (transfer-panel-ownership
    (panel-id uint)
    (new-owner principal)
    (transfer-type (string-ascii 50))
    (documentation-hash (buff 32))
    )
    (let
        (
            (transfer-id (var-get next-transfer-id))
            (ownership (unwrap! (map-get? panel-ownership panel-id) ERR_PANEL_NOT_FOUND))
        )
        ;; Check authorization
        (asserts! (is-panel-owner panel-id) ERR_NOT_CURRENT_OWNER)
        
        ;; Create transfer record
        (map-set transfer-history transfer-id {
            panel-id: panel-id,
            from-owner: tx-sender,
            to-owner: new-owner,
            from-installation: (get installation-id ownership),
            to-installation: none,
            transfer-date: stacks-block-height,
            transfer-type: transfer-type,
            documentation-hash: documentation-hash,
            verified: false
        })
        
        ;; Update panel ownership
        (map-set panel-ownership panel-id
            (merge ownership {
                current-owner: new-owner,
                last-updated: stacks-block-height
            })
        )
        
        ;; Add transfer to panel history
        (add-transfer-to-panel panel-id transfer-id)
        
        ;; Update counter
        (var-set next-transfer-id (+ transfer-id u1))
        
        (ok transfer-id)
    )
)

;; Decommission installation
(define-public (decommission-installation
    (installation-id uint)
    (decommission-notes (string-ascii 500))
    )
    (let
        (
            (installation (unwrap! (map-get? installations installation-id) ERR_INSTALLATION_NOT_FOUND))
        )
        ;; Check authorization
        (asserts! (is-eq tx-sender (get owner installation)) ERR_NOT_AUTHORIZED)
        
        ;; Check not already decommissioned
        (asserts! (not (is-eq (get status installation) STATUS_DECOMMISSIONED)) ERR_ALREADY_DECOMMISSIONED)
        
        ;; Update installation status
        (map-set installations installation-id
            (merge installation {
                status: STATUS_DECOMMISSIONED,
                decommission-date: (some stacks-block-height),
                notes: decommission-notes
            })
        )
        
        (ok true)
    )
)

;; ========================================
;; READ-ONLY FUNCTIONS
;; ========================================

;; Get panel ownership details
(define-read-only (get-panel-ownership (panel-id uint))
    (map-get? panel-ownership panel-id)
)

;; Get installation details
(define-read-only (get-installation (installation-id uint))
    (map-get? installations installation-id)
)

;; Get installation panels
(define-read-only (get-installation-panels (installation-id uint))
    (map-get? installation-panels installation-id)
)

;; Get owner's installations
(define-read-only (get-owner-installations (owner principal))
    (map-get? owner-installations owner)
)

;; Get panel transfer history
(define-read-only (get-panel-transfers (panel-id uint))
    (map-get? panel-transfers panel-id)
)

;; Get transfer details
(define-read-only (get-transfer (transfer-id uint))
    (map-get? transfer-history transfer-id)
)

;; Get total installations count
(define-read-only (get-total-installations)
    (var-get total-installations)
)

;; Get next available IDs
(define-read-only (get-next-ids)
    {
        next-installation-id: (var-get next-installation-id),
        next-transfer-id: (var-get next-transfer-id)
    }
)

;; Get installation by location hash
(define-read-only (get-installation-by-location (latitude uint) (longitude uint))
    (let
        (
            (location-hash (generate-location-hash latitude longitude))
        )
        (match (map-get? location-installations location-hash)
            installation-id (map-get? installations installation-id)
            none
        )
    )
)

;; ========================================
;; ADMIN FUNCTIONS
;; ========================================

;; Verify transfer (admin function)
(define-public (verify-transfer (transfer-id uint))
    (begin
        (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
        (match (map-get? transfer-history transfer-id)
            transfer
            (begin
                (map-set transfer-history transfer-id
                    (merge transfer { verified: true })
                )
                (ok true)
            )
            ERR_PANEL_NOT_FOUND
        )
    )
)

;; Update contract owner
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

