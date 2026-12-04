import 'package:flutter/material.dart';
import '../../utils/error_handler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/appwrite_facade.dart';

import '../../config/appwrite_backend_config.dart';
import '../../services/appwrite_client.dart';
import '../../providers/auth_provider.dart';
import '../../providers/language_provider.dart';
import '../../utils/responsive_utils.dart';
import '../../widgets/guest_access_indicator.dart';
import '../../widgets/error_widget.dart';
import '../../widgets/custom_app_bar.dart';
import '../../widgets/modern_dropdown.dart';

/// Screen for authenticated users to submit meal and natural remedy recipes
class RecipeSubmissionScreen extends ConsumerStatefulWidget {
  const RecipeSubmissionScreen({super.key});

  @override
  ConsumerState<RecipeSubmissionScreen> createState() =>
      _RecipeSubmissionScreenState();
}

class _RecipeSubmissionScreenState extends ConsumerState<RecipeSubmissionScreen>
    with SingleTickerProviderStateMixin {
  final _mealFormKey = GlobalKey<FormState>();
  final _remedyFormKey = GlobalKey<FormState>();
  late final TablesDB _tables = TablesDB(appwriteClient);
  late TabController _tabController;
  bool _isSubmitting = false;

  // Meal recipe controllers & dropdown state
  final _mealNameController = TextEditingController();
  final _mealServingsController = TextEditingController();
  final _mealIngredientsController = TextEditingController();
  final _mealInstructionsController = TextEditingController();
  final _mealBenefitsController = TextEditingController();
  final _mealCulturalController = TextEditingController();
  String? _mealCategory;
  String? _mealDifficulty;
  String? _mealPrepTime;

  // Remedy recipe controllers & dropdown state
  final _remedyNameController = TextEditingController();
  final _remedyIngredientsController = TextEditingController();
  final _remedyInstructionsController = TextEditingController();
  final _remedyUsageController = TextEditingController();
  final _remedyBenefitsController = TextEditingController();
  final _remedyPrecautionsController = TextEditingController();
  final _remedySourceController = TextEditingController();
  String? _remedyCategory;
  String? _remedyDifficulty;
  String? _remedyPrepTime;

  // Recipe categories
  final List<String> _mealCategories = [
    'Breakfast',
    'Lunch',
    'Dinner',
    'Snacks',
    'Beverages',
    'Traditional Nigerian',
    'Vegetarian',
    'Vegan',
    'Diabetic-Friendly',
    'Heart-Healthy',
  ];

  final List<String> _remedyCategories = [
    'Digestive Health',
    'Respiratory Health',
    'Immune Support',
    'Pain Relief',
    'Skin Care',
    'Mental Wellness',
    'Heart Health',
    'Blood Sugar',
    'Traditional Nigerian',
    'Herbal Teas',
  ];

  final List<String> _difficultyLevels = ['Easy', 'Medium', 'Hard'];
  final List<String> _preparationTimes = [
    '5-15 minutes',
    '15-30 minutes',
    '30-60 minutes',
    '1-2 hours',
    '2+ hours'
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _mealNameController.dispose();
    _mealServingsController.dispose();
    _mealIngredientsController.dispose();
    _mealInstructionsController.dispose();
    _mealBenefitsController.dispose();
    _mealCulturalController.dispose();
    _remedyNameController.dispose();
    _remedyIngredientsController.dispose();
    _remedyInstructionsController.dispose();
    _remedyUsageController.dispose();
    _remedyBenefitsController.dispose();
    _remedyPrecautionsController.dispose();
    _remedySourceController.dispose();
    super.dispose();
  }

  String? _validateText(
    String? value, {
    bool requiredField = true,
    int? minLength,
    int? maxLength,
  }) {
    final trimmed = value?.trim() ?? '';
    if (requiredField && trimmed.isEmpty) {
      return 'This field is required';
    }
    if (trimmed.isNotEmpty) {
      if (minLength != null && trimmed.length < minLength) {
        return 'Must be at least $minLength characters';
      }
      if (maxLength != null && trimmed.length > maxLength) {
        return 'Must be at most $maxLength characters';
      }
    }
    return null;
  }

  String? _validateIntRange(String? value, {required int min, required int max}) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return 'This field is required';
    final parsed = int.tryParse(trimmed);
    if (parsed == null) return 'Please enter a valid whole number';
    if (parsed < min || parsed > max) {
      return 'Must be between $min and $max';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final translate = ref.watch(translationProvider);

    return authState.when(
      data: (user) {
        if (user == null) {
          return _buildUnauthenticatedView(context, translate);
        }
        return _buildAuthenticatedView(context, translate, user);
      },
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (_, __) => Scaffold(
        body: AppErrorWidget(
          title: 'Recipe submission is unavailable',
          message:
              'We could not verify your account. Check your connection and try again.',
          actionText: 'Retry',
          onAction: () => ref.invalidate(authStateProvider),
        ),
      ),
    );
  }

  Widget _buildUnauthenticatedView(
      BuildContext context, String Function(String) translate) {
    return Scaffold(
      appBar: CustomAppBar(
        title: translate('recipe_submission'),
      ),
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(ResponsiveUtils.getResponsiveValue(
              context: context, mobile: 16, tablet: 20, desktop: 24)),
          child: const GuestAccessIndicator(
            featureName: 'Recipe Sharing',
            description:
                'Create an account to share your healthy recipes and natural remedies with the community!',
            showAsCard: true,
          ),
        ),
      ),
    );
  }

  Widget _buildAuthenticatedView(
      BuildContext context, String Function(String) translate, AppUser user) {
    return Scaffold(
      appBar: CustomAppBar(
        title: translate('submit_recipe'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(
              icon: const Icon(Icons.restaurant),
              text: translate('meal_recipe'),
            ),
            Tab(
              icon: const Icon(Icons.healing),
              text: translate('natural_remedy'),
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _KeepAliveTab(child: _buildMealRecipeForm(context, translate)),
          _KeepAliveTab(child: _buildRemedyRecipeForm(context, translate)),
        ],
      ),
    );
  }

  Widget _buildMealRecipeForm(
      BuildContext context, String Function(String) translate) {
    return SingleChildScrollView(
      padding: context.responsivePadding,
      child: SafeArea(
        top: false,
        child: Form(
        key: _mealFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Recipe Name
            TextFormField(
              controller: _mealNameController,
              decoration: InputDecoration(
                labelText: translate('recipe_name'),
                hintText: translate('enter_recipe_name'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              validator: (v) => _validateText(v, minLength: 3, maxLength: 100),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Category
            _buildModernFormDropdown(
              value: _mealCategory,
              labelText: translate('category'),
              options: _mealCategories,
              onChanged: (val) => setState(() => _mealCategory = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Difficulty Level
            _buildModernFormDropdown(
              value: _mealDifficulty,
              labelText: translate('difficulty_level'),
              options: _difficultyLevels,
              onChanged: (val) => setState(() => _mealDifficulty = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Preparation Time
            _buildModernFormDropdown(
              value: _mealPrepTime,
              labelText: translate('preparation_time'),
              options: _preparationTimes,
              onChanged: (val) => setState(() => _mealPrepTime = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Servings
            TextFormField(
              controller: _mealServingsController,
              decoration: InputDecoration(
                labelText: translate('servings'),
                hintText: translate('number_of_servings'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              keyboardType: TextInputType.number,
              validator: (v) => _validateIntRange(v, min: 1, max: 50),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Ingredients
            TextFormField(
              controller: _mealIngredientsController,
              decoration: InputDecoration(
                labelText: translate('ingredients'),
                hintText: translate('list_ingredients_separated_by_lines'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 8,
              validator: (v) => _validateText(v, minLength: 10),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Instructions
            TextFormField(
              controller: _mealInstructionsController,
              decoration: InputDecoration(
                labelText: translate('cooking_instructions'),
                hintText: translate('step_by_step_instructions'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 10,
              validator: (v) => _validateText(v, minLength: 20),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Nutritional Benefits
            TextFormField(
              controller: _mealBenefitsController,
              decoration: InputDecoration(
                labelText: translate('nutritional_benefits'),
                hintText: translate('describe_health_benefits'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 4,
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Cultural Significance
            TextFormField(
              controller: _mealCulturalController,
              decoration: InputDecoration(
                labelText: translate('cultural_significance'),
                hintText: translate('cultural_or_traditional_importance'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 3,
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 20, tablet: 24, desktop: 28)),

            // Submit Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isSubmitting
                    ? null
                    : () => _submitMealRecipe(context, translate),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(translate('submit_recipe')),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildRemedyRecipeForm(
      BuildContext context, String Function(String) translate) {
    return SingleChildScrollView(
      padding: context.responsivePadding,
      child: SafeArea(
        top: false,
        child: Form(
        key: _remedyFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Remedy Name
            TextFormField(
              controller: _remedyNameController,
              decoration: InputDecoration(
                labelText: translate('remedy_name'),
                hintText: translate('enter_remedy_name'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              validator: (v) => _validateText(v, minLength: 3, maxLength: 100),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Category
            _buildModernFormDropdown(
              value: _remedyCategory,
              labelText: translate('health_category'),
              options: _remedyCategories,
              onChanged: (val) => setState(() => _remedyCategory = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Difficulty Level
            _buildModernFormDropdown(
              value: _remedyDifficulty,
              labelText: translate('difficulty_level'),
              options: _difficultyLevels,
              onChanged: (val) => setState(() => _remedyDifficulty = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Preparation Time
            _buildModernFormDropdown(
              value: _remedyPrepTime,
              labelText: translate('preparation_time'),
              options: _preparationTimes,
              onChanged: (val) => setState(() => _remedyPrepTime = val),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Ingredients/Materials
            TextFormField(
              controller: _remedyIngredientsController,
              decoration: InputDecoration(
                labelText: translate('ingredients_materials'),
                hintText: translate('list_natural_ingredients'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 6,
              validator: (v) => _validateText(v, minLength: 10),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Preparation Instructions
            TextFormField(
              controller: _remedyInstructionsController,
              decoration: InputDecoration(
                labelText: translate('preparation_instructions'),
                hintText: translate('step_by_step_preparation'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 8,
              validator: (v) => _validateText(v, minLength: 20),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Usage Instructions
            TextFormField(
              controller: _remedyUsageController,
              decoration: InputDecoration(
                labelText: translate('usage_instructions'),
                hintText: translate('how_to_use_remedy'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 4,
              validator: (v) => _validateText(v),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Health Benefits
            TextFormField(
              controller: _remedyBenefitsController,
              decoration: InputDecoration(
                labelText: translate('health_benefits'),
                hintText: translate('describe_health_benefits'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 4,
              validator: (v) => _validateText(v),
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Precautions
            TextFormField(
              controller: _remedyPrecautionsController,
              decoration: InputDecoration(
                labelText: translate('precautions_warnings'),
                hintText: translate('safety_precautions'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 3,
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 12, tablet: 16, desktop: 20)),

            // Traditional Source
            TextFormField(
              controller: _remedySourceController,
              decoration: InputDecoration(
                labelText: translate('traditional_source'),
                hintText: translate('cultural_or_family_source'),
                border: OutlineInputBorder(
                  borderRadius: context.responsiveBorderRadius,
                ),
              ),
              maxLines: 2,
            ),
            SizedBox(
                height: ResponsiveUtils.getResponsiveValue(
                    context: context, mobile: 18, tablet: 24, desktop: 30)),

            // Submit Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isSubmitting
                    ? null
                    : () => _submitRemedyRecipe(context, translate),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(translate('submit_remedy')),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _submitMealRecipe(
      BuildContext context, String Function(String) translate) async {
    if (!(_mealFormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSubmitting = true;
    });

    // Capture all translations and context-dependent objects before async operations
    final successMessage = translate('recipe_submitted_successfully');
    final errorMessage = translate('error_submitting_recipe');
    final messenger = ScaffoldMessenger.of(context);

    try {
      final currentUser = ref.read(currentUserProvider);

      if (currentUser == null) {
        throw Exception('User not authenticated');
      }

      // Create meal recipe data
      final recipeData = {
        'name': _mealNameController.text.trim(),
        'type': 'meal',
        'category': _mealCategory,
        'difficulty': _mealDifficulty,
        'prep_time': _mealPrepTime,
        'servings': int.parse(_mealServingsController.text.trim()),
        'ingredients': _mealIngredientsController.text.trim(),
        'instructions': _mealInstructionsController.text.trim(),
        'nutritional_benefits': _mealBenefitsController.text.trim(),
        'cultural_significance': _mealCulturalController.text.trim(),
        'submitted_by': currentUser.uid,
        'submitted_by_email': currentUser.email,
        'status': 'pending_review',
        'created_at': DateTime.now().toIso8601String(),
      };

      await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.userSubmittedRecipesCollectionId,
        rowId: ID.unique(),
        data: recipeData,
      );

      if (!mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text(successMessage),
          backgroundColor: Colors.green,
        ),
      );

      // Reset form
      _mealFormKey.currentState?.reset();
      _mealNameController.clear();
      _mealServingsController.clear();
      _mealIngredientsController.clear();
      _mealInstructionsController.clear();
      _mealBenefitsController.clear();
      _mealCulturalController.clear();
      setState(() {
        _mealCategory = null;
        _mealDifficulty = null;
        _mealPrepTime = null;
      });
    } catch (e) {
      if (!mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text('$errorMessage: ${ErrorHandler.getUserFriendlyMessage(e)}'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Future<void> _submitRemedyRecipe(
      BuildContext context, String Function(String) translate) async {
    if (!(_remedyFormKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSubmitting = true;
    });

    // Capture all translations and context-dependent objects before async operations
    final successMessage = translate('remedy_submitted_successfully');
    final errorMessage = translate('error_submitting_remedy');
    final messenger = ScaffoldMessenger.of(context);

    try {
      final currentUser = ref.read(currentUserProvider);

      if (currentUser == null) {
        throw Exception('User not authenticated');
      }

      // Create remedy recipe data
      final recipeData = {
        'name': _remedyNameController.text.trim(),
        'type': 'natural_remedy',
        'category': _remedyCategory,
        'difficulty': _remedyDifficulty,
        'prep_time': _remedyPrepTime,
        'ingredients': _remedyIngredientsController.text.trim(),
        'instructions': _remedyInstructionsController.text.trim(),
        'usage_instructions': _remedyUsageController.text.trim(),
        'health_benefits': _remedyBenefitsController.text.trim(),
        'precautions': _remedyPrecautionsController.text.trim(),
        'traditional_source': _remedySourceController.text.trim(),
        'submitted_by': currentUser.uid,
        'submitted_by_email': currentUser.email,
        'status': 'pending_review',
        'created_at': DateTime.now().toIso8601String(),
      };

      await _tables.createRow(
        databaseId: AppwriteBackendConfig.databaseId,
        tableId: AppwriteBackendConfig.userSubmittedHealthTipsCollectionId,
        rowId: ID.unique(),
        data: recipeData,
      );

      if (!mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text(successMessage),
          backgroundColor: Colors.green,
        ),
      );

      // Reset form
      _remedyFormKey.currentState?.reset();
      _remedyNameController.clear();
      _remedyIngredientsController.clear();
      _remedyInstructionsController.clear();
      _remedyUsageController.clear();
      _remedyBenefitsController.clear();
      _remedyPrecautionsController.clear();
      _remedySourceController.clear();
      setState(() {
        _remedyCategory = null;
        _remedyDifficulty = null;
        _remedyPrepTime = null;
      });
    } catch (e) {
      if (!mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text('$errorMessage: ${ErrorHandler.getUserFriendlyMessage(e)}'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  Widget _buildModernFormDropdown({
    required String? value,
    required String labelText,
    required List<String> options,
    required ValueChanged<String?> onChanged,
  }) {
    return ModernDropdownFormField<String>(
      value: value,
      validator: (val) =>
          (val == null || val.trim().isEmpty) ? 'This field is required' : null,
      decoration: InputDecoration(
        labelText: labelText,
        border: OutlineInputBorder(
          borderRadius: context.responsiveBorderRadius,
        ),
      ),
      items: options
          .map((opt) => DropdownMenuItem<String>(
                value: opt,
                child: Text(opt),
              ))
          .toList(),
      onChanged: onChanged,
    );
  }
}

class _KeepAliveTab extends StatefulWidget {
  final Widget child;
  const _KeepAliveTab({required this.child});

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
