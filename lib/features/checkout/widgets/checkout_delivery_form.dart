import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/app_colors.dart';
import '../../../core/constants/app_spacing.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/validators/validators.dart';
import '../../authentication/widgets/custom_text_field.dart';

/// Delivery information form card matching the LUXE Grocery design system.
class CheckoutForm extends StatelessWidget {
  const CheckoutForm({
    super.key,
    required this.formKey,
    required this.fullNameController,
    required this.phoneController,
    required this.addressController,
    required this.cityAreaController,
    required this.instructionsController,
    this.enabled = true,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController fullNameController;
  final TextEditingController phoneController;
  final TextEditingController addressController;
  final TextEditingController cityAreaController;
  final TextEditingController instructionsController;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.pureWhite,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius - 4),
        border: Border.all(color: AppColors.borderGray),
        boxShadow: [
          BoxShadow(
            color: AppColors.forestGreen.withValues(alpha: 0.04),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: AbsorbPointer(
        absorbing: !enabled,
        child: Form(
          key: formKey,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.lightSage,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.local_shipping_outlined,
                        size: 20,
                        color: AppColors.forestGreen,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Delivery Address',
                            style: GoogleFonts.poppins(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: AppColors.forestGreen,
                            ),
                          ),
                          Text(
                            'Where should we deliver your fresh groceries?',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.mutedGray,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                CustomTextField(
                  label: AppStrings.fullName,
                  hint: AppStrings.fullNameHint,
                  icon: Icons.person_outline,
                  controller: fullNameController,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  validator: Validators.fullName,
                ),
                const SizedBox(height: 14),
                CustomTextField(
                  label: 'Phone Number',
                  hint: 'e.g. +20 100 123 4567',
                  icon: Icons.phone_outlined,
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  validator: Validators.phoneNumber,
                ),
                const SizedBox(height: 14),
                CustomTextField(
                  label: 'Delivery Address',
                  hint: 'Street name, building, floor, apartment',
                  icon: Icons.location_on_outlined,
                  controller: addressController,
                  keyboardType: TextInputType.streetAddress,
                  textCapitalization: TextCapitalization.sentences,
                  autofillHints: const [AutofillHints.fullStreetAddress],
                  maxLines: 2,
                  minLines: 1,
                  validator: Validators.deliveryAddress,
                ),
                const SizedBox(height: 14),
                CustomTextField(
                  label: 'City / Area',
                  hint: 'e.g. New Cairo, Zamalek, Maadi',
                  icon: Icons.location_city_outlined,
                  controller: cityAreaController,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.addressCity],
                  validator: Validators.cityArea,
                ),
                const SizedBox(height: 14),
                CustomTextField(
                  label: 'Additional Delivery Instructions (Optional)',
                  hint: 'Gate code, landmark, or drop-off note',
                  icon: Icons.notes_outlined,
                  controller: instructionsController,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  maxLines: 3,
                  minLines: 2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
