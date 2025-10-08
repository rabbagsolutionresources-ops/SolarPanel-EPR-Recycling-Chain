;; SolarPanel EPR Recycling Chain - Manufacturer and Serial Registry Contract
;; This contract manages the registration of solar panel manufacturers and serialization
;; of panels/modules with unique identifiers, warranty data, and manufacturing specifications.

;; ========================================
;; CONSTANTS
;; ========================================

;; Error codes
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_MANUFACTURER_EXISTS (err u101))
(define-constant ERR_MANUFACTURER_NOT_FOUND (err u102))
(define-constant ERR_PANEL_EXISTS (err u103))
(define-constant ERR_PANEL_NOT_FOUND (err u104))
(define-constant ERR_INVALID_WARRANTY (err u105))
(define-constant ERR_INVALID_CAPACITY (err u106))
(define-constant ERR_INVALID_SERIAL (err u107))

;; Maximum values
(define-constant MAX_WARRANTY_YEARS u50)
(define-constant MAX_CAPACITY_WATTS u2000)
(define-constant MIN_CAPACITY_WATTS u50)

;; Panel technology types
(define-constant TECH_MONOCRYSTALLINE u1)
(define-constant TECH_POLYCRYSTALLINE u2)
(define-constant TECH_THIN_FILM u3)
(define-constant TECH_BIFACIAL u4)

;; ========================================
;; DATA MAPS AND VARIABLES
;; ========================================

;; Contract owner (deployer)
(define-data-var contract-owner principal tx-sender)

;; Global counters
(define-data-var next-manufacturer-id uint u1)
(define-data-var next-panel-id uint u1)
(define-data-var total-panels-registered uint u0)

;; Manufacturer registry: manufacturer-id -> manufacturer details
(define-map manufacturers
    uint
    {
        owner: principal,
        company-name: (string-ascii 100),
        license-number: (string-ascii 50),
        location: (string-ascii 100),
        registration-date: uint,
        is-active: bool,
        total-panels-produced: uint
    }
)

;; Principal to manufacturer ID mapping
(define-map principal-to-manufacturer principal uint)

;; Panel registry: panel-id -> panel details
(define-map panels
    uint
    {
        manufacturer-id: uint,
        serial-number: (string-ascii 50),
        model: (string-ascii 50),
        capacity-watts: uint,
        technology-type: uint,
        manufacturing-date: uint,
        warranty-years: uint,
        is-registered: bool,
        production-batch: (string-ascii 20)
    }
)

;; Serial number to panel ID mapping for quick lookups
(define-map serial-to-panel (string-ascii 50) uint)

;; Manufacturer panel tracking: manufacturer-id -> list of panel IDs
(define-map manufacturer-panels uint (list 10000 uint))

;; ========================================
;; PRIVATE FUNCTIONS
;; ========================================

;; Check if caller is contract owner
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

;; Check if caller is authorized manufacturer
(define-private (is-authorized-manufacturer (manufacturer-id uint))
    (match (map-get? manufacturers manufacturer-id)
        manufacturer (and 
            (is-eq tx-sender (get owner manufacturer))
            (get is-active manufacturer)
        )
        false
    )
)

;; Validate technology type
(define-private (is-valid-technology (tech-type uint))
    (or (is-eq tech-type TECH_MONOCRYSTALLINE)
        (or (is-eq tech-type TECH_POLYCRYSTALLINE)
            (or (is-eq tech-type TECH_THIN_FILM)
                (is-eq tech-type TECH_BIFACIAL)
            )
        )
    )
)

;; Validate capacity range
(define-private (is-valid-capacity (capacity uint))
    (and (>= capacity MIN_CAPACITY_WATTS)
         (<= capacity MAX_CAPACITY_WATTS)
    )
)

;; Validate warranty period
(define-private (is-valid-warranty (years uint))
    (and (> years u0)
         (<= years MAX_WARRANTY_YEARS)
    )
)

;; Add panel to manufacturer's panel list
(define-private (add-panel-to-manufacturer (manufacturer-id uint) (panel-id uint))
    (let
        (
            (current-panels (default-to (list) (map-get? manufacturer-panels manufacturer-id)))
        )
        (map-set manufacturer-panels manufacturer-id (unwrap-panic (as-max-len? (append current-panels panel-id) u10000)))
    )
)

;; Update manufacturer panel count
(define-private (increment-manufacturer-panels (manufacturer-id uint))
    (match (map-get? manufacturers manufacturer-id)
        manufacturer 
        (map-set manufacturers manufacturer-id
            (merge manufacturer {
                total-panels-produced: (+ (get total-panels-produced manufacturer) u1)
            })
        )
        false
    )
)

;; ========================================
;; PUBLIC FUNCTIONS
;; ========================================

;; Register a new manufacturer
(define-public (register-manufacturer 
    (company-name (string-ascii 100))
    (license-number (string-ascii 50))
    (location (string-ascii 100))
    )
    (let
        (
            (manufacturer-id (var-get next-manufacturer-id))
        )
        ;; Check if manufacturer already registered
        (asserts! (is-none (map-get? principal-to-manufacturer tx-sender)) ERR_MANUFACTURER_EXISTS)
        
        ;; Register manufacturer
        (map-set manufacturers manufacturer-id {
            owner: tx-sender,
            company-name: company-name,
            license-number: license-number,
            location: location,
            registration-date: stacks-block-height,
            is-active: true,
            total-panels-produced: u0
        })
        
        ;; Create principal mapping
        (map-set principal-to-manufacturer tx-sender manufacturer-id)
        
        ;; Initialize empty panel list for manufacturer
        (map-set manufacturer-panels manufacturer-id (list))
        
        ;; Increment next ID
        (var-set next-manufacturer-id (+ manufacturer-id u1))
        
        (ok manufacturer-id)
    )
)

;; Register a new solar panel
(define-public (register-panel
    (serial-number (string-ascii 50))
    (model (string-ascii 50))
    (capacity-watts uint)
    (technology-type uint)
    (warranty-years uint)
    (production-batch (string-ascii 20))
    )
    (let
        (
            (panel-id (var-get next-panel-id))
            (manufacturer-id-opt (map-get? principal-to-manufacturer tx-sender))
        )
        ;; Validate inputs
        (asserts! (is-some manufacturer-id-opt) ERR_MANUFACTURER_NOT_FOUND)
        (asserts! (is-none (map-get? serial-to-panel serial-number)) ERR_PANEL_EXISTS)
        (asserts! (is-valid-capacity capacity-watts) ERR_INVALID_CAPACITY)
        (asserts! (is-valid-technology technology-type) ERR_INVALID_SERIAL)
        (asserts! (is-valid-warranty warranty-years) ERR_INVALID_WARRANTY)
        
        (let
            (
                (manufacturer-id (unwrap-panic manufacturer-id-opt))
            )
            ;; Verify manufacturer is active
            (asserts! (is-authorized-manufacturer manufacturer-id) ERR_NOT_AUTHORIZED)
            
            ;; Register panel
            (map-set panels panel-id {
                manufacturer-id: manufacturer-id,
                serial-number: serial-number,
                model: model,
                capacity-watts: capacity-watts,
                technology-type: technology-type,
                manufacturing-date: stacks-block-height,
                warranty-years: warranty-years,
                is-registered: true,
                production-batch: production-batch
            })
            
            ;; Create serial number mapping
            (map-set serial-to-panel serial-number panel-id)
            
            ;; Add to manufacturer's panel list
            (add-panel-to-manufacturer manufacturer-id panel-id)
            
            ;; Update counters
            (increment-manufacturer-panels manufacturer-id)
            (var-set next-panel-id (+ panel-id u1))
            (var-set total-panels-registered (+ (var-get total-panels-registered) u1))
            
            (ok panel-id)
        )
    )
)

;; Get manufacturer details
(define-read-only (get-manufacturer (manufacturer-id uint))
    (map-get? manufacturers manufacturer-id)
)

;; Get manufacturer by principal
(define-read-only (get-manufacturer-by-principal (principal-addr principal))
    (match (map-get? principal-to-manufacturer principal-addr)
        manufacturer-id (map-get? manufacturers manufacturer-id)
        none
    )
)

;; Get panel details
(define-read-only (get-panel (panel-id uint))
    (map-get? panels panel-id)
)

;; Get panel by serial number
(define-read-only (get-panel-by-serial (serial-number (string-ascii 50)))
    (match (map-get? serial-to-panel serial-number)
        panel-id (map-get? panels panel-id)
        none
    )
)

;; Get manufacturer's panels
(define-read-only (get-manufacturer-panels (manufacturer-id uint))
    (map-get? manufacturer-panels manufacturer-id)
)

;; Get total panels registered globally
(define-read-only (get-total-panels-registered)
    (var-get total-panels-registered)
)

;; Get next available IDs (for external reference)
(define-read-only (get-next-ids)
    {
        next-manufacturer-id: (var-get next-manufacturer-id),
        next-panel-id: (var-get next-panel-id)
    }
)

;; Deactivate manufacturer (admin only)
(define-public (deactivate-manufacturer (manufacturer-id uint))
    (begin
        (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
        (match (map-get? manufacturers manufacturer-id)
            manufacturer 
            (begin
                (map-set manufacturers manufacturer-id
                    (merge manufacturer { is-active: false })
                )
                (ok true)
            )
            ERR_MANUFACTURER_NOT_FOUND
        )
    )
)

;; Update contract owner (current owner only)
(define-public (set-contract-owner (new-owner principal))
    (begin
        (asserts! (is-contract-owner) ERR_NOT_AUTHORIZED)
        (var-set contract-owner new-owner)
        (ok true)
    )
)

